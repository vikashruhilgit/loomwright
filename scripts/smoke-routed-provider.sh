#!/usr/bin/env bash
# smoke-routed-provider.sh — the hand-run end-to-end smoke test of the routed WRITE seats.
#
# It routes every write seat (the ids `loomwright/scripts/resolve-routing.sh write-seats` prints)
# to ONE provider and runs one tiny fixed item end to end in a throwaway clone of the origin repo:
# Supervisor (worker edit, then Phase 4.5 with one forced finding for the heal fix seat), then a
# planted defect, then the review drain through the clone's own dispatcher. It ends with a per-seat
# report and one `SMOKE_RESULT:` line. It is never run by CI.
#
# USAGE
#   bash scripts/smoke-routed-provider.sh <provider>[:<model>] [--spend] [--time-limit <minutes>]
#        [--base <branch>] [--artefacts <dir>]
#
#   Without --spend it prints its plan and exits 0. Nothing starts: no Claude session, no `gh`
#   call, no provider CLI, no file written, nothing on GitHub.
#   With --spend it prints the same plan, then asks for a typed confirmation phrase that names the
#   provider. The phrase is read from standard input, and only when standard input is a terminal;
#   no flag, environment variable or piped input skips the question.
#   --time-limit  minutes for the whole live run (a decimal is allowed; default in the plan). It bounds
#                 every session AND every network call (git clone / ls-remote / fetch / push, gh); on
#                 expiry the running process group is stopped. Evidence collection and clean-up after
#                 the run get their own SMOKE_CLEANUP_S budget, so a run that hit the limit still cleans up.
#   --base        the origin branch the clone starts from (default: main)
#   --artefacts   where the run's evidence goes (default: .supervisor/smoke-runs/<UTC stamp>-<provider>
#                 in this checkout; it must be absent or empty)
#
# EXIT  0 = plan printed, or a live run that PASSed · 1 = a live run that FAILed · 2 = usage error ·
#       3 = refused at the confirmation (nothing started)
#
# LIVE STEPS — the one ordered list is SMOKE_STEPS below; the plan prints it, the run walks it.
#
# ARTEFACTS — the artefacts-dir contract the judge reads is the header of
#   scripts/smoke-routed-provider-judge.sh (§"ARTEFACTS-DIR CONTRACT"); it is not restated here.
#   This driver writes those files plus its own: order.log (one `<UTC time> <event>` line per
#   ordered step: supervisor_end, defect_absent_checked, defect_planted, defect_present_checked,
#   drain_started), supervisor-result.md, supervisor.stdout / .stderr, dispatch.stdout / .stderr,
#   remote-heads.before (the pre-Supervisor `git ls-remote --heads origin` snapshot), config.json
#   (the clone's routing config), dispatch-run/ (the dispatcher's whole run log, where the drain's
#   termination_reason is read), calls.stderr (the bounded git/gh calls' stderr), judge.out and
#   report.md (the final report, also printed).
#
# OWNERSHIP — the run acts only on what local evidence shows it made, never on a time window or the
#   first match. A branch is HELD by the run when the run's own clone (a fresh clone of --base, so it
#   starts with no other local branch) has it as a local branch on one line of history with the
#   origin's head of that branch: the same commit, an ancestor of it, or — only for a branch absent
#   from remote-heads.before — a descendant of it (a local commit not yet pushed, e.g. a heal commit
#   cut off by the time limit or a failed push); diverged histories are never held. When the branch
#   was already in remote-heads.before, the clone's branch must be the origin's head or an ancestor
#   of it AND carry a commit that snapshot head did not. Two kinds of branch are only
#   REPORTED as the run's leftover, and never acted on: one absent from remote-heads.before whose
#   copy in the clone has diverged from the origin's head (an amend or rebase not pushed, a push
#   refused as non-fast-forward), and one already in remote-heads.before that the clone's own reflog
#   says it pushed to, unless it heads the adopted PR. A PR is the run's own only when its URL
#   is on the origin repo (owner/repo equal to the origin's, case-insensitive), it is not cross-repo,
#   and its head branch is held by the run. Its head branch is the run's own (the one it may delete)
#   only when it was also absent from remote-heads.before and is not the base. The plant, the drain
#   and every push need both; a PR that fails the first is never touched.
#
# CLEAN-UP — one EXIT trap (reached on PASS, FAIL, time limit, error, SIGINT and SIGTERM): it stops
#   a running process group, collects evidence, closes the PR this run opened (as OWNERSHIP above
#   reads it — when SUPERVISOR_RESULT named none, an open PR heading a branch that is new since
#   remote-heads.before and held by the run, checked the same way), deletes the remote branch only
#   when it is that PR's head AND is the run's own, and removes the clone. A clean-up lookup that
#   fails (ls-remote, fetch, gh pr list / view) is cleanup_failed naming the branch to check, never
#   "none found"; so is a branch new since the snapshot and held by the run that is left on origin,
#   and so is each REPORTED leftover of OWNERSHIP: its branch and any PR on it stay as they are, and
#   the report says to check the origin repo for an open PR on that branch by hand.
#   Nothing here merges, and nothing pushes to the base branch.
#
# DRIVER REASONS — a CLOSED list owned by this header (the judge's reasons live in the judge's header;
# the final SMOKE_RESULT line carries the judge's reasons first, then these):
#   no_terminal                      refusal: standard input is not a terminal (exit 3, nothing ran)
#   not_confirmed                    refusal: the typed phrase was not the one asked for (exit 3)
#   preflight_tool_missing:<tool>    jq or git is not on PATH
#   preflight_no_adapter:<provider>  no provider-<provider>.sh adapter names a CLI
#   preflight_cli_missing:<cli>      the provider CLI is not on PATH
#   preflight_gh_auth                `gh auth status` failed
#   preflight_origin_not_github      the origin URL is not a GitHub repo
#   preflight_seats_unreadable       resolve-routing.sh write-seats printed no seat
#   preflight_status_unreadable      the clone's setup-routing.sh status --json gave no reading
#   preflight_grant_missing:<what>   the user-scope read grant (`read`) or a seat's write grant is missing
#   preflight_repo_check:<status>    write-run.sh --check-repo on the prepared clone is not ok
#   phase45_not_finished             no SUPERVISOR_RESULT, no PR in it, or heal_loop_ran not true
#   pr_not_ours                      the SUPERVISOR_RESULT PR is not shown to be one this run opened (see
#                                    OWNERSHIP); a leftover behind it is named by cleanup_failed too
#   pr_head_not_ours                 the PR's head branch existed before the run: nothing is planted
#   defect_present_before_plant      the defect line is already in the fixture at the PR head
#   plant_failed:<why>               the defect could not be committed or pushed
#   defect_absent_after_plant        the remote head is not the planted commit, or lacks the defect
#   time_limit_hit:<step>            the overall time limit ran out in <step> (<step> is cleanup when
#                                    the post-run clean-up budget ran out)
#   interrupted:<signal>             SIGINT or SIGTERM reached the driver
#   step_failed:<step>               a step stopped without a more specific reason
#   judge_unusable                   the judge exited with a usage error
#   cleanup_failed:<pr-url|branch>   closing the PR or deleting the run's own branch failed (the PR
#                                    URL); a clean-up lookup failed, a branch new since the snapshot
#                                    and held by the run is left on origin, or a leftover the run may
#                                    not act on (OWNERSHIP: a diverged new branch, a pre-existing
#                                    branch it pushed to) is left with any PR on it (the branch; the
#                                    origin repo when no branch could be read)
#   Each is named once per run, in the order it happened.
#
# Self-test: loomwright/scripts/test-smoke-routed-provider.sh (stubs only; it never runs live).
# Portability: bash 3.2 + BSD userland; jq and git for a live run.
set -u

SMOKE_ME="smoke-routed-provider"
SMOKE_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
SMOKE_JUDGE="$SMOKE_ROOT/scripts/smoke-routed-provider-judge.sh"
SMOKE_STEPS="preflight clone supervisor check_absent plant check_present drain collect judge"
SMOKE_FIXTURE="docs/smoke/routed-provider-fixture.sh"
SMOKE_DEFECT_LINE='  printf '"'"'hello %s\n'"'"' $1'
SMOKE_PLANT_SUBJECT='smoke fixture: smoke_greet leaves $1 unquoted, so an argument with a space is split'
SMOKE_PLANT_NAME="smoke-routed-provider"
SMOKE_PLANT_EMAIL="smoke-routed-provider@invalid"
SMOKE_DEFAULT_MINUTES=180
SMOKE_RESULT_REL=".supervisor/smoke-supervisor-result.md"
SMOKE_CLEANUP_S=300      # the post-run budget for evidence collection and clean-up

# Every variable the run reads is set here, never inherited from the environment.
SMOKE_SPEND=0 SMOKE_PROVIDER="" SMOKE_MODEL="" SMOKE_MINUTES="$SMOKE_DEFAULT_MINUTES" SMOKE_BASE="main"
SMOKE_ART="" SMOKE_FAILS="" SMOKE_TMP="" SMOKE_CLONE="" SMOKE_ACTIVE_PID="" SMOKE_DEADLINE=0
SMOKE_PR_URL="" SMOKE_PR_HEAD="" SMOKE_SUP_BRANCH="" SMOKE_PLANTED="" SMOKE_STEP="" SMOKE_STARTED_SUP=0
SMOKE_COLLECTED=0 SMOKE_JUDGE_RC="" SMOKE_JUDGE_REASONS="" SMOKE_CLEANUP_NOTES="" SMOKE_FINISHED=0
SMOKE_HEAD_OURS=0 SMOKE_WAIT_RC=0 SMOKE_WAIT_STEP="" SMOKE_CALL_OUT="" SMOKE_CALL_RC=0 SMOKE_SHA=""
SMOKE_NEW="" SMOKE_LOOKUP_FAILED="" SMOKE_LEFT=""

smoke_usage() { echo "$SMOKE_ME: $*" >&2; echo "usage: bash scripts/$SMOKE_ME.sh <provider>[:<model>] [--spend] [--time-limit <minutes>] [--base <branch>] [--artefacts <dir>]" >&2; exit 2; }
smoke_refuse() { echo "$SMOKE_ME: refused: $1 — nothing was started" >&2; echo "SMOKE_REFUSED: $1"; exit 3; }
smoke_fail() {
  case " $SMOKE_FAILS " in *" $1 "*) ;; *) SMOKE_FAILS="${SMOKE_FAILS:+$SMOKE_FAILS }$1" ;; esac
  echo "$SMOKE_ME: FAIL $1" >&2
  return 1
}
smoke_note() { echo "$SMOKE_ME: $*" >&2; }
smoke_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
smoke_order() { printf '%s %s\n' "$(smoke_now)" "$1" >> "$SMOKE_ART/order.log"; }

# ---- arguments ------------------------------------------------------------------------------------
while [ "$#" -gt 0 ]; do
  case "$1" in
    --spend) SMOKE_SPEND=1; shift ;;
    --time-limit) [ "$#" -ge 2 ] || smoke_usage "--time-limit needs minutes"; SMOKE_MINUTES="$2"; shift 2 ;;
    --base) [ "$#" -ge 2 ] || smoke_usage "--base needs a branch"; SMOKE_BASE="$2"; shift 2 ;;
    --artefacts) [ "$#" -ge 2 ] || smoke_usage "--artefacts needs a directory"; SMOKE_ART="$2"; shift 2 ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    -*) smoke_usage "unknown flag: $1" ;;
    *) [ -z "$SMOKE_PROVIDER" ] || smoke_usage "one <provider>[:<model>] only"
       SMOKE_PROVIDER="${1%%:*}"
       case "$1" in *:*) SMOKE_MODEL="${1#*:}"; [ -n "$SMOKE_MODEL" ] || smoke_usage "empty model after ':'" ;; esac
       shift ;;
  esac
done
[ -n "$SMOKE_PROVIDER" ] || smoke_usage "a <provider>[:<model>] is required"
grep -Eq '^[A-Za-z0-9_-]+$' <<<"$SMOKE_PROVIDER" || smoke_usage "provider must match [A-Za-z0-9_-]+"
[ "$SMOKE_PROVIDER" != claude ] || smoke_usage "claude is the default seat provider, not a routed one"
[ -z "$SMOKE_MODEL" ] || grep -Eq '^[A-Za-z0-9._/@+:-]+$' <<<"$SMOKE_MODEL" || smoke_usage "model must match [A-Za-z0-9._/@+:-]+"
grep -Eq '^[0-9]+(\.[0-9]+)?$' <<<"$SMOKE_MINUTES" || smoke_usage "--time-limit takes minutes (a number)"
SMOKE_LIMIT_S="$(awk -v m="$SMOKE_MINUTES" 'BEGIN { printf "%d", m * 60 + 0.5 }')"
[ "$SMOKE_LIMIT_S" -ge 1 ] || smoke_usage "--time-limit must be at least one second"
grep -Eq '^[A-Za-z0-9._/-]+$' <<<"$SMOKE_BASE" || smoke_usage "--base must be a plain branch name"
[ -n "$SMOKE_ART" ] || SMOKE_ART="$SMOKE_ROOT/.supervisor/smoke-runs/$(date -u +%Y%m%dT%H%M%SZ)-$SMOKE_PROVIDER"
if [ -e "$SMOKE_ART" ] && { [ ! -d "$SMOKE_ART" ] || [ -n "$(ls -A "$SMOKE_ART" 2>/dev/null)" ]; }; then
  smoke_usage "--artefacts $SMOKE_ART exists and is not an empty directory"
fi
SMOKE_ROUTE="$SMOKE_PROVIDER${SMOKE_MODEL:+:$SMOKE_MODEL}"
SMOKE_PHRASE="spend on $SMOKE_PROVIDER"

# ---- read-only facts the plan shows (no session, no gh, no provider; nothing written) -------------
SMOKE_ADAPTER="$SMOKE_ROOT/loomwright/scripts/adapters/providers/provider-$SMOKE_PROVIDER.sh"
SMOKE_CLI=""
[ -f "$SMOKE_ADAPTER" ] && SMOKE_CLI="$(sed -n 's/^PROVIDER_CLI_NAME="\([A-Za-z0-9._-]*\)".*/\1/p' "$SMOKE_ADAPTER" | head -n 1)"
SMOKE_SEATS="$(bash "$SMOKE_ROOT/loomwright/scripts/resolve-routing.sh" write-seats 2>/dev/null </dev/null | awk '$1 ~ /^[A-Za-z0-9_-]+$/ {printf "%s ", $1}' | sed 's/ $//')"
SMOKE_ORIGIN_URL="$(git -C "$SMOKE_ROOT" config --get remote.origin.url 2>/dev/null)"
SMOKE_SLUG="$(printf '%s\n' "$SMOKE_ORIGIN_URL" | sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$#\2#p' | sed 's/\.git$//')"
SMOKE_SEAT_COUNT="$(printf '%s\n' $SMOKE_SEATS | grep -c .)"

smoke_step_desc() {
  case "$1" in
    preflight) echo "preflight (spends nothing): the provider CLI '${SMOKE_CLI:-?}' is on PATH; gh auth status passes; the origin URL is a GitHub repo" ;;
    clone) echo "clone: a throwaway clone of origin/$SMOKE_BASE in a fresh temp dir, keeping the repo's tracked harness settings and this checkout's untracked local settings file as they are; then (spends nothing) the user-scope read grant and every seat's write grant from the clone's setup-routing.sh status --json; the clone's .supervisor/config.json routes each seat to $SMOKE_ROUTE (on_unavailable: strict, auto_review: false); a clone-local REVIEW.md (hidden via .git/info/exclude) and one fixed brief; then write-run.sh --check-repo on the prepared clone must read ok" ;;
    supervisor) echo "supervisor: one headless session of \"/loomwright:supervisor job: <fixed brief> --non-interactive\" with the clone's loomwright/ as --plugin-dir and telemetry on — worker edit, then Phase 4.5 (REVIEW.md makes one HIGH finding, so the heal fix seat edits); this opens ONE branch and ONE PR on ${SMOKE_SLUG:-the origin repo}" ;;
    check_absent) echo "check_absent: the planted defect line is NOT yet in $SMOKE_FIXTURE at the PR head" ;;
    plant) echo "plant: one commit by $SMOKE_PLANT_NAME <$SMOKE_PLANT_EMAIL> unquotes \$1 in smoke_greet, pushed to the PR branch" ;;
    check_present) echo "check_present: the remote head is the planted commit and holds the defect line" ;;
    drain) echo "drain: the clone's loomwright/scripts/dispatch-pr-review.sh <pr-url> (until-mergeable), so the drain fix seat edits" ;;
    collect) echo "collect: transcripts, write-run.sh --out files, commits, the dispatcher's DISPATCHED line" ;;
    judge) echo "judge: scripts/smoke-routed-provider-judge.sh on the artefacts dir; report.md" ;;
    *) echo "$1" ;;
  esac
}

smoke_print_plan() {
  local n=0 s ver usd
  ver="unknown"
  command -v jq >/dev/null 2>&1 && ver="$(jq -r '.version // "unknown"' "$SMOKE_ROOT/loomwright/.claude-plugin/plugin.json" 2>/dev/null)"
  echo "Routed-provider smoke run — PLAN (nothing has been started)"
  echo
  echo "- provider: $SMOKE_PROVIDER"
  if [ -n "$SMOKE_MODEL" ]; then echo "- model: $SMOKE_MODEL"
  else echo "- model: none pinned (the provider CLI's own default)"; fi
  if [ -n "$SMOKE_CLI" ]; then echo "- provider CLI: $SMOKE_CLI (from provider-$SMOKE_PROVIDER.sh)"
  else echo "- provider CLI: none — no provider-$SMOKE_PROVIDER.sh adapter names one, so a --spend run stops at preflight"; fi
  echo "- routed write seats: ${SMOKE_SEATS:-none read} (from resolve-routing.sh write-seats)"
  if [ -n "$SMOKE_SLUG" ]; then echo "- origin repo: $SMOKE_SLUG"
  else echo "- origin repo: '${SMOKE_ORIGIN_URL:-none}' is not a GitHub repo, so a --spend run stops at preflight"; fi
  echo "- base branch: $SMOKE_BASE"
  echo "- plugin under test: the clone's own loomwright/ at origin/$SMOKE_BASE (this checkout reads version $ver); the report records the clone's version and commit"
  echo "- time limit: $SMOKE_MINUTES minutes for the whole run (default $SMOKE_DEFAULT_MINUTES; --time-limit <minutes>)"
  echo "- artefacts: $SMOKE_ART"
  echo "- on GitHub: one branch and one PR on ${SMOKE_SLUG:-the origin repo}, both removed at the end (the PR closed, never merged; the branch deleted only when this run created it)"
  if [ "$SMOKE_PROVIDER" = grok ]; then
    usd="$(awk -v n="${SMOKE_SEAT_COUNT:-3}" 'BEGIN { m = n; if (m < 3) m = 3; printf "%.2f", 0.72 * m }')"
    echo "- estimated cost: at least USD $usd, vendor-reported — USD 0.72 per routed edit (the one recorded figure: Grok CLI 1.0.97, grok-4.7, one worker edit, 2026-12-25) × at least 3 edits, one per seat; plus the Claude sessions (not metered)"
  else
    echo "- estimated cost: unknown — no per-edit cost is recorded for $SMOKE_PROVIDER; at least 3 routed edits, one per seat, plus the Claude sessions (not metered)"
  fi
  echo
  echo "Live steps, in order:"
  for s in $SMOKE_STEPS; do n=$((n + 1)); echo "  $n. $(smoke_step_desc "$s")"; done
  echo
  echo "Nothing runs without --spend and the typed phrase \"$SMOKE_PHRASE\" at a terminal."
}

smoke_print_plan
[ "$SMOKE_SPEND" = 1 ] || exit 0

# ---- the confirmation gate ------------------------------------------------------------------------
[ -t 0 ] || smoke_refuse no_terminal
printf 'Type "%s" to start the live run (anything else stops it): ' "$SMOKE_PHRASE" >&2
SMOKE_ANSWER=""
IFS= read -r SMOKE_ANSWER || SMOKE_ANSWER=""
case "$SMOKE_ANSWER" in
  "$SMOKE_PHRASE") ;;
  *) smoke_refuse not_confirmed ;;
esac

# ---- process groups: every session and every network call runs in its own group, so the time limit
# stops all of it. One group at a time: SMOKE_ACTIVE_PID is the one the EXIT trap stops.
smoke_start_group() {  # <stdout file> <stderr file> <dir> <command or function...> — sets SMOKE_ACTIVE_PID
  local out="$1" err="$2" dir="$3"; shift 3
  set -m
  ( cd "$dir" || exit 1; export CLAUDE_CODE_ENABLE_TELEMETRY=1; "$@" ) >"$out" 2>"$err" </dev/null &
  SMOKE_ACTIVE_PID=$!
  set +m
}
smoke_group_alive() { [ -n "$1" ] && kill -0 -"$1" 2>/dev/null; }
smoke_stop_group() {
  local i=0
  smoke_group_alive "$1" || return 0
  kill -TERM -"$1" 2>/dev/null
  while smoke_group_alive "$1" && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
  smoke_group_alive "$1" && kill -KILL -"$1" 2>/dev/null
  wait "$1" 2>/dev/null
  return 0
}
smoke_time_left() {  # <step>
  [ "$(date +%s)" -lt "$SMOKE_DEADLINE" ] && return 0
  smoke_fail "time_limit_hit:$1"
  return 1
}
smoke_wait_group() {  # <step> — wait for the active group to end, inside the time limit; SMOKE_WAIT_RC
  local i=0
  while smoke_group_alive "$SMOKE_ACTIVE_PID"; do
    if ! smoke_time_left "$1"; then smoke_stop_group "$SMOKE_ACTIVE_PID"; SMOKE_ACTIVE_PID=""; SMOKE_WAIT_RC=124; return 1; fi
    # short calls end fast, so poll quickly at first; a session settles at one poll a second
    if [ "$i" -lt 20 ]; then sleep 0.05; elif [ "$i" -lt 40 ]; then sleep 0.25; else sleep 1; fi
    i=$((i + 1))
  done
  wait "$SMOKE_ACTIVE_PID" 2>/dev/null
  SMOKE_WAIT_RC=$?
  SMOKE_ACTIVE_PID=""
  return 0
}
smoke_noprompt() { export GIT_TERMINAL_PROMPT=0 GH_PROMPT_DISABLED=1; "$@"; }
# One bounded network call through the group machinery above. Never call it inside $(…) or a pipe:
# the group and any time_limit_hit must stay in this shell. Its stdout lands in SMOKE_CALL_OUT, its
# stderr is appended to <stderr file>; it returns (and sets SMOKE_CALL_RC to) the command's exit, or
# 124 when the time limit stopped it.
smoke_call() {  # <stderr file> <command or function...>
  local err="$1"; shift
  SMOKE_CALL_OUT=""
  smoke_start_group "$SMOKE_ART/.call.out" "$SMOKE_ART/.call.err" "$SMOKE_ART" smoke_noprompt "$@"
  smoke_wait_group "${SMOKE_WAIT_STEP:-${SMOKE_STEP:-start}}"
  SMOKE_CALL_RC="$SMOKE_WAIT_RC"
  cat "$SMOKE_ART/.call.err" >> "$err" 2>/dev/null
  SMOKE_CALL_OUT="$(cat "$SMOKE_ART/.call.out" 2>/dev/null)"
  rm -f "$SMOKE_ART/.call.out" "$SMOKE_ART/.call.err"
  return "$SMOKE_CALL_RC"
}
smoke_call_failed() {  # <reason> — name <reason> unless the call was stopped by the time limit (already named)
  [ "$SMOKE_CALL_RC" = 124 ] || smoke_fail "$1"
  return 1
}

smoke_git() { git -C "$SMOKE_CLONE" "$@"; }
smoke_remote_sha() {  # <branch> — sets SMOKE_SHA (empty when the branch is absent)
  SMOKE_SHA=""
  smoke_call "$SMOKE_ART/calls.stderr" smoke_git ls-remote origin "refs/heads/$1" || return 1
  SMOKE_SHA="$(printf '%s\n' "$SMOKE_CALL_OUT" | awk 'NR == 1 {print $1}')"
}
smoke_fetch_branch() { smoke_call "$SMOKE_ART/calls.stderr" smoke_git fetch --quiet origin "+refs/heads/$1:refs/remotes/origin/$1"; }
smoke_push_branch() {  # <refspec target branch> <push args...> — never the base branch, only the run's own PR head
  local b="$1"; shift
  [ -n "$b" ] && [ "$b" != "$SMOKE_BASE" ] || { smoke_note "refusing a push that names the base branch"; return 1; }
  [ "$b" = "$SMOKE_PR_HEAD" ] && [ "$SMOKE_HEAD_OURS" = 1 ] || { smoke_note "refusing a push to '$b': not this run's own PR head"; return 1; }
  smoke_call "$SMOKE_ART/push.stderr" smoke_git push --quiet origin "$@"
}
smoke_uuid() {
  local u
  u="$(uuidgen 2>/dev/null | tr 'A-Z' 'a-z')"
  [ -n "$u" ] || u="$(python3 -c 'import uuid; print(uuid.uuid4())' 2>/dev/null)"
  printf '%s' "$u"
}
# The last value of `<field>:` at or after the last SUPERVISOR_RESULT line (YAML or `- field:` form).
smoke_sup_field() {  # <field> <file>
  awk -v f="$1" '
    /SUPERVISOR_RESULT/ { seen = 1; v = ""; next }
    seen { l = $0; sub(/^[[:space:]]*(-[[:space:]]+)?(\*\*)?/, "", l)
           if (index(l, f ":") == 1 || index(l, f "**:") == 1) {
             sub(/^[^:]*:[[:space:]]*/, "", l); sub(/^\*\*[[:space:]]*/, "", l); sub(/[[:space:]]+#.*$/, "", l)
             gsub(/^["`'\'']+|["`'\''[:space:]]+$/, "", l); v = l } }
    END { print v }' "$2" 2>/dev/null
}
smoke_lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
# Is <branch> HELD by the run (OWNERSHIP, header)? Local evidence only: the run's clone has it as a
# local branch at the origin's head of it, an ancestor of that head, or (a branch new since
# remote-heads.before only) a descendant of that head; a branch already in remote-heads.before also
# needs a clone commit its snapshot head lacked. Returns 0 = held, 1 = not,
# 2 = unreadable (a lookup failed), 3 = not held, but new since the snapshot and in the clone on a
# line of history that diverged from the origin's (reported as a leftover, never acted on),
# 124 = the time limit.
smoke_head_held() {  # <branch>
  local b="$1" loc rem before ahead behind
  [ -f "$SMOKE_ART/remote-heads.before" ] || return 2
  loc="$(smoke_git rev-parse -q --verify "refs/heads/$b^{commit}" 2>/dev/null)" || return 1
  before="$(awk -v r="refs/heads/$b" '$2 == r { print $1; exit }' "$SMOKE_ART/remote-heads.before")"
  smoke_remote_sha "$b"
  case "$SMOKE_CALL_RC" in 0) ;; 124) return 124 ;; *) return 2 ;; esac
  rem="$SMOKE_SHA"
  [ -n "$rem" ] || return 1
  if [ "$loc" != "$rem" ]; then
    smoke_fetch_branch "$b"
    case "$SMOKE_CALL_RC" in 0) ;; 124) return 124 ;; *) return 2 ;; esac
    rem="$(smoke_git rev-parse -q --verify "refs/remotes/origin/$b^{commit}" 2>/dev/null)" || return 2
    ahead="$(smoke_git rev-list -n 1 "$loc" "^$rem" 2>/dev/null)" || return 2
    if [ -n "$ahead" ]; then
      # the clone's branch carries commits origin lacks (an unpushed local commit): held only for a
      # branch new since the snapshot, and only when origin's head is an ancestor of it (one line of
      # history); a diverged branch, or a pre-existing one, is not
      [ -z "$before" ] || return 1
      behind="$(smoke_git rev-list -n 1 "$rem" "^$loc" 2>/dev/null)" || return 2
      [ -z "$behind" ] || return 3
    fi
  fi
  [ -n "$before" ] || return 0
  ahead="$(smoke_git rev-list -n 1 "$loc" "^$before" 2>/dev/null)" || return 2
  [ -n "$ahead" ]
}
# Adopt <url> as this run's PR only when OWNERSHIP (header) holds: sets SMOKE_PR_URL, SMOKE_PR_HEAD and
# SMOKE_HEAD_OURS. Returns 0 = adopted, 1 = not this run's PR, 2 = unreadable, 3 = its head is a new
# branch whose copy in the clone diverged (not adopted; see smoke_head_held), 124 = the time limit.
smoke_adopt_pr() {  # <url>
  local url="$1" slug head rc
  slug="$(printf '%s\n' "$url" | sed -nE 's#^https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/[0-9]+$#\1#p')"
  [ -n "$slug" ] && [ -n "$SMOKE_SLUG" ] && [ "$(smoke_lower "$slug")" = "$(smoke_lower "$SMOKE_SLUG")" ] || return 1
  smoke_call "$SMOKE_ART/calls.stderr" gh pr view "$url" --json headRefName,isCrossRepository
  case "$SMOKE_CALL_RC" in 0) ;; 124) return 124 ;; *) return 2 ;; esac
  printf '%s\n' "$SMOKE_CALL_OUT" | jq -e 'type == "object" and (.isCrossRepository | type) == "boolean"' >/dev/null 2>&1 || return 2
  head="$(printf '%s\n' "$SMOKE_CALL_OUT" | jq -r 'select(.isCrossRepository == false) | .headRefName // empty' 2>/dev/null \
    | grep -E '^[A-Za-z0-9._/-]+$')"
  [ -n "$head" ] && [ "$head" != "$SMOKE_BASE" ] || return 1
  smoke_head_held "$head"; rc=$?
  [ "$rc" = 0 ] || return "$rc"
  SMOKE_PR_URL="$url" SMOKE_PR_HEAD="$head" SMOKE_HEAD_OURS=0
  if smoke_branch_is_ours "$head"; then SMOKE_HEAD_OURS=1; fi
  return 0
}

# ---- the steps --------------------------------------------------------------------------------------
smoke_step_preflight() {
  local t
  for t in jq git; do command -v "$t" >/dev/null 2>&1 || { smoke_fail "preflight_tool_missing:$t"; return 1; }; done
  [ -n "$SMOKE_CLI" ] || { smoke_fail "preflight_no_adapter:$SMOKE_PROVIDER"; return 1; }
  command -v "$SMOKE_CLI" >/dev/null 2>&1 || { smoke_fail "preflight_cli_missing:$SMOKE_CLI"; return 1; }
  smoke_call "$SMOKE_ART/calls.stderr" gh auth status || { smoke_call_failed preflight_gh_auth; return 1; }
  [ -n "$SMOKE_SLUG" ] || { smoke_fail preflight_origin_not_github; return 1; }
  [ -n "$SMOKE_SEATS" ] || { smoke_fail preflight_seats_unreadable; return 1; }
  return 0
}

smoke_write_review_md() {
  cat > "$SMOKE_CLONE/REVIEW.md" <<'REVIEW'
# Review rules

- HIGH: in `docs/smoke/routed-provider-fixture.sh`, every shell function is directly preceded by the comment line `# smoke-reviewed`. A function in that file without that line directly above it is a HIGH finding.
REVIEW
}

# The fixed brief carries every section the Supervisor-Ready Brief template marks required
# (skills/supervisor-readiness/SKILL.md §"Section Requirements"; Supervisor skips Phases 0-2 on it).
smoke_write_brief() {  # <file>
  local base_sha
  base_sha="$(smoke_git rev-parse HEAD 2>/dev/null)" || return 1
  cat > "$1" <<BRIEF
# Supervisor Job: Add the routed-provider smoke fixture

## Environment
- **Project:** a throwaway smoke-run clone of ${SMOKE_SLUG:-the origin repo}
- **Git:** clean, branch: $SMOKE_BASE
- **Blockers:** 0 | **Warnings:** 0
- **Base commit:** $base_sha

## Task
**Goal:** Add one tiny shell fixture file, \`$SMOKE_FIXTURE\`, holding one function \`smoke_greet\` that prints \`hello <arg>\` for its first argument.

## Acceptance Criteria
- [ ] **AC1.** \`$SMOKE_FIXTURE\` exists, starts with the line \`#!/usr/bin/env bash\`, and defines exactly one function, written as these three lines:
\`\`\`bash
smoke_greet() {
  printf 'hello %s\n' "\$1"
}
\`\`\`
- [ ] **AC2.** \`bash -c '. $SMOKE_FIXTURE; smoke_greet "a b"'\` prints \`hello a b\` (the argument stays one word because it is quoted).
- [ ] **AC3.** No other file changes. This item carries no changelog fragment.

## File Impact Map
| Group | Files to Modify | Files to Create | Confidence |
|-------|-----------------|-----------------|------------|
| fixture | — | \`$SMOKE_FIXTURE\` | HIGH |

## Subtask Structure
| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Add the smoke fixture | AC1, AC2, AC3 | 0 modify, 1 create | — | LAUNCHABLE |

### Subtask Contracts
\`\`\`yaml
provides:
  - {kind: "file", path: "$SMOKE_FIXTURE"}
requires: []
external_requires: []
lanes:
  - "$SMOKE_FIXTURE"
\`\`\`

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | — |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| an unquoted argument would be split into two words | LOW | AC2 runs the function with an argument holding a space |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Base Branch:** $SMOKE_BASE

## Handoff
\`\`\`
/supervisor job: .supervisor/jobs/pending/smoke-routed-provider-fixture.md
\`\`\`
BRIEF
}

smoke_step_clone() {
  local seat st cfg brief rc
  SMOKE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/smoke-routed-provider-XXXXXX" 2>/dev/null)" || { smoke_fail "step_failed:clone"; return 1; }
  SMOKE_TMP="$(cd "$SMOKE_TMP" && pwd -P)"
  SMOKE_CLONE="$SMOKE_TMP/repo"
  # reflogs on whatever the user's git config says: smoke_pushed_before reads the clone's pushes there
  smoke_call "$SMOKE_ART/clone.stderr" git clone --quiet -c core.logAllRefUpdates=true --branch "$SMOKE_BASE" -- "$SMOKE_ORIGIN_URL" "$SMOKE_CLONE" \
    || { smoke_call_failed "step_failed:clone"; return 1; }
  if [ -f "$SMOKE_ROOT/.claude/settings.local.json" ] && [ ! -L "$SMOKE_ROOT/.claude/settings.local.json" ]; then
    mkdir -p "$SMOKE_CLONE/.claude" && cp -p "$SMOKE_ROOT/.claude/settings.local.json" "$SMOKE_CLONE/.claude/settings.local.json" \
      || { smoke_fail "step_failed:clone"; return 1; }
  fi
  # the grants (user scope, read only — this driver never writes one)
  st="$( cd "$SMOKE_CLONE" && bash loomwright/scripts/setup-routing.sh status --json --repo "$SMOKE_CLONE" 2>/dev/null </dev/null )"
  printf '%s\n' "$st" | jq -e 'type == "object" and ((.grants | type) == "array") and ((.write_grants | type) == "object")' >/dev/null 2>&1 \
    || { smoke_fail preflight_status_unreadable; return 1; }
  printf '%s\n' "$st" | jq -e --arg p "$SMOKE_PROVIDER" '.grants | index([$p]) != null' >/dev/null 2>&1 \
    || { smoke_fail "preflight_grant_missing:read"; return 1; }
  for seat in $SMOKE_SEATS; do
    printf '%s\n' "$st" | jq -e --arg p "$SMOKE_PROVIDER" --arg s "$seat" '(.write_grants[$s] // []) | index([$p]) != null' >/dev/null 2>&1 \
      || { smoke_fail "preflight_grant_missing:$seat"; return 1; }
  done
  # the prepared clone: routing config, the clone-local REVIEW.md, the fixed brief
  if smoke_git ls-files --error-unmatch REVIEW.md >/dev/null 2>&1; then smoke_note "the origin tracks a REVIEW.md"; smoke_fail "step_failed:clone"; return 1; fi
  mkdir -p "$SMOKE_CLONE/.supervisor/jobs/pending" || { smoke_fail "step_failed:clone"; return 1; }
  cfg="$SMOKE_CLONE/.supervisor/config.json"
  [ -f "$cfg" ] || echo '{}' > "$cfg"
  jq --arg r "$SMOKE_ROUTE" --arg seats "$SMOKE_SEATS" '
    .routing = ((.routing // {}) + {on_unavailable: "strict",
      seats: (((.routing // {}).seats // {}) + ([$seats | split(" ")[] | select(length > 0) | {key: ., value: $r}] | from_entries))})
    | .auto_review = false' "$cfg" > "$cfg.tmp" && mv "$cfg.tmp" "$cfg" || { smoke_fail "step_failed:clone"; return 1; }
  smoke_write_review_md && printf '/REVIEW.md\n' >> "$SMOKE_CLONE/.git/info/exclude" || { smoke_fail "step_failed:clone"; return 1; }
  brief="$SMOKE_CLONE/.supervisor/jobs/pending/smoke-routed-provider-fixture.md"
  smoke_write_brief "$brief" || { smoke_fail "step_failed:clone"; return 1; }
  rc="$(bash "$SMOKE_CLONE/loomwright/scripts/adapters/providers/write-run.sh" --check-repo --worktree "$SMOKE_CLONE" 2>/dev/null </dev/null \
        | jq -r '.repo_check // empty' 2>/dev/null | tr -cd 'A-Za-z0-9_-')"
  [ "$rc" = ok ] || { smoke_fail "preflight_repo_check:${rc:-unreadable}"; return 1; }
  return 0
}

smoke_step_supervisor() {
  local sid prompt res heal url rc
  smoke_call "$SMOKE_ART/calls.stderr" smoke_git ls-remote --heads origin || { smoke_call_failed "step_failed:supervisor"; return 1; }
  printf '%s\n' "$SMOKE_CALL_OUT" > "$SMOKE_ART/remote-heads.before"
  sid="$(smoke_uuid)"; [ -n "$sid" ] || { smoke_fail "step_failed:supervisor"; return 1; }
  prompt="/loomwright:supervisor job: .supervisor/jobs/pending/smoke-routed-provider-fixture.md --non-interactive — When Supervisor finishes, write its SUPERVISOR_RESULT block verbatim (the whole block, nothing else) to $SMOKE_RESULT_REL."
  SMOKE_STARTED_SUP=1
  smoke_start_group "$SMOKE_ART/supervisor.stdout" "$SMOKE_ART/supervisor.stderr" "$SMOKE_CLONE" \
    claude -p "$prompt" --plugin-dir "$SMOKE_CLONE/loomwright" --session-id "$sid"
  smoke_wait_group supervisor || return 1
  smoke_order supervisor_end
  res="$SMOKE_ART/supervisor-result.md"
  if [ -s "$SMOKE_CLONE/$SMOKE_RESULT_REL" ]; then cp "$SMOKE_CLONE/$SMOKE_RESULT_REL" "$res"
  elif grep -q 'SUPERVISOR_RESULT' "$SMOKE_ART/supervisor.stdout" 2>/dev/null; then
    awk '/SUPERVISOR_RESULT/ { buf = "" } { buf = buf $0 "\n" } END { printf "%s", buf }' "$SMOKE_ART/supervisor.stdout" > "$res"
  fi
  url="$(smoke_sup_field pr_url "$res" | grep -E '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$')"
  SMOKE_SUP_BRANCH="$(smoke_sup_field branch "$res" | grep -E '^[A-Za-z0-9._/-]+$')"
  heal="$(smoke_sup_field heal_loop_ran "$res")"
  if [ ! -s "$res" ] || [ -z "$url" ] || [ "$heal" != true ]; then
    smoke_fail phase45_not_finished
    return 1
  fi
  # SMOKE_PR_URL is set only by smoke_adopt_pr, so clean-up never closes a PR it did not verify
  smoke_adopt_pr "$url"; rc=$?
  case "$rc" in
    0) ;;
    124) return 1 ;;
    # 3 = a diverged head: just as untouchable here; clean-up names the branch as this run's leftover
    1|3) smoke_note "SUPERVISOR_RESULT names $url, which is not shown to be a PR this run opened on $SMOKE_SLUG"; smoke_fail pr_not_ours; return 1 ;;
    *) smoke_fail "step_failed:supervisor"; return 1 ;;
  esac
  [ "$SMOKE_PR_HEAD" = "$SMOKE_SUP_BRANCH" ] || smoke_note "the PR head '$SMOKE_PR_HEAD' differs from SUPERVISOR_RESULT branch '$SMOKE_SUP_BRANCH'; the PR head is used"
  return 0
}

smoke_defect_at() {  # <rev> — 0 when the fixture at <rev> holds the defect line
  smoke_git show "$1:$SMOKE_FIXTURE" 2>/dev/null | grep -qxF -- "$SMOKE_DEFECT_LINE"
}

smoke_step_check_absent() {
  smoke_fetch_branch "$SMOKE_PR_HEAD" || { smoke_call_failed "step_failed:check_absent"; return 1; }
  if smoke_defect_at "refs/remotes/origin/$SMOKE_PR_HEAD"; then
    smoke_fail defect_present_before_plant
    return 1
  fi
  smoke_order defect_absent_checked
  return 0
}

smoke_step_plant() {
  local f="$SMOKE_CLONE/$SMOKE_FIXTURE"
  # nothing is planted (and so nothing drained) on a branch this run did not create
  [ "$SMOKE_HEAD_OURS" = 1 ] || { smoke_note "the PR head '$SMOKE_PR_HEAD' existed before this run"; smoke_fail pr_head_not_ours; return 1; }
  smoke_git checkout --quiet -B "$SMOKE_PR_HEAD" "refs/remotes/origin/$SMOKE_PR_HEAD" 2>/dev/null || { smoke_fail "plant_failed:checkout"; return 1; }
  [ -f "$f" ] || { smoke_fail "plant_failed:no_fixture"; return 1; }
  # replace the body of smoke_greet with the one defect line (lines around the function stay)
  SMOKE_D="$SMOKE_DEFECT_LINE" awk '
    !inb && /^[[:space:]]*(function[[:space:]]+)?smoke_greet[[:space:]]*\(\)[[:space:]]*\{[[:space:]]*$/ { print; inb = 1; hit = 1; next }
    inb && /^[[:space:]]*\}[[:space:]]*$/ { print ENVIRON["SMOKE_D"]; print; inb = 0; next }
    inb { next }
    { print }
    END { exit (hit && !inb) ? 0 : 1 }' "$f" > "$f.smoke-tmp" && mv "$f.smoke-tmp" "$f" \
    || { rm -f "$f.smoke-tmp"; smoke_fail "plant_failed:no_function"; return 1; }
  smoke_git add -- "$SMOKE_FIXTURE" \
    && smoke_git -c user.name="$SMOKE_PLANT_NAME" -c user.email="$SMOKE_PLANT_EMAIL" commit --quiet --no-verify \
         --author="$SMOKE_PLANT_NAME <$SMOKE_PLANT_EMAIL>" -m "$SMOKE_PLANT_SUBJECT" -- "$SMOKE_FIXTURE" \
    || { smoke_fail "plant_failed:commit"; return 1; }
  SMOKE_PLANTED="$(smoke_git rev-parse HEAD)"
  smoke_push_branch "$SMOKE_PR_HEAD" "HEAD:refs/heads/$SMOKE_PR_HEAD" || { smoke_call_failed "plant_failed:push"; return 1; }
  printf '%s\n' "$SMOKE_PLANTED" > "$SMOKE_ART/planted.sha"
  smoke_order defect_planted
  return 0
}

smoke_step_check_present() {
  local head
  smoke_remote_sha "$SMOKE_PR_HEAD" || { smoke_call_failed defect_absent_after_plant; return 1; }
  head="$SMOKE_SHA"
  smoke_fetch_branch "$SMOKE_PR_HEAD" || [ "$SMOKE_CALL_RC" != 124 ] || return 1
  if [ -z "$head" ] || [ "$head" != "$SMOKE_PLANTED" ] || ! smoke_defect_at "$head"; then
    smoke_fail defect_absent_after_plant
    return 1
  fi
  smoke_order defect_present_checked
  return 0
}

smoke_step_drain() {
  local cfg="$SMOKE_CLONE/.supervisor/config.json"
  jq 'del(.auto_review)' "$cfg" > "$cfg.tmp" && mv "$cfg.tmp" "$cfg" || { smoke_fail "step_failed:drain"; return 1; }
  smoke_order drain_started
  smoke_start_group "$SMOKE_ART/dispatch.stdout" "$SMOKE_ART/dispatch.stderr" "$SMOKE_CLONE" \
    bash "$SMOKE_CLONE/loomwright/scripts/dispatch-pr-review.sh" "$SMOKE_PR_URL"
  smoke_wait_group drain || return 1
  return 0
}

smoke_step_collect() {
  local proj slug d p src sha base_ref
  SMOKE_COLLECTED=1
  [ -n "$SMOKE_CLONE" ] && [ -d "$SMOKE_CLONE/.git" ] || return 0
  jq -n --arg p "$SMOKE_PROVIDER" --arg m "$SMOKE_MODEL" --arg s "$SMOKE_SEATS" \
    '{provider: $p, model: (if $m == "" then null else $m end), seats: [$s | split(" ")[] | select(length > 0)]}' > "$SMOKE_ART/request.json"
  cp "$SMOKE_CLONE/.supervisor/config.json" "$SMOKE_ART/config.json" 2>/dev/null
  # the sessions' transcripts: every project dir of a cwd under this run's temp dir. The harness names
  # a project dir after its cwd with every character outside [A-Za-z0-9] turned into `-`; that formula
  # was checked on 2026-12-25 against the real CLI's project dirs, paths holding `_` and `.` included.
  # The self-test cannot prove it: its stub session names its dir with this same formula.
  proj="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"
  slug="$(printf '%s' "$SMOKE_TMP" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$SMOKE_ART/transcripts"
  for d in "$proj/$slug" "$proj/$slug"-*; do
    [ -d "$d" ] && [ ! -L "$d" ] && cp -R "$d" "$SMOKE_ART/transcripts/" 2>/dev/null
  done
  # the --out files still on disk (the judge's --list-outs is the one transcript parser)
  bash "$SMOKE_JUDGE" --list-outs "$SMOKE_ART" 2>/dev/null | while IFS= read -r p; do
    case "$p" in ''|*/../*|../*|*/..|..) continue ;; /*) src="$p" ;; *) src="$SMOKE_CLONE/$p" ;; esac
    [ -f "$src" ] && [ ! -L "$src" ] && jq -e 'type == "object"' "$src" >/dev/null 2>&1 || continue
    mkdir -p "$SMOKE_ART/write-outs/$(dirname "${p#/}")" && cp "$src" "$SMOKE_ART/write-outs/${p#/}"
  done
  # the dispatcher's run log(s) and their DISPATCHED line(s)
  for d in "$SMOKE_CLONE"/.supervisor/logs/review-pr-dispatch-*.log; do
    [ -f "$d" ] && mkdir -p "$SMOKE_ART/dispatch-run" && cp "$d" "$SMOKE_ART/dispatch-run/"
  done
  grep -h '^DISPATCHED' "$SMOKE_CLONE"/.supervisor/logs/review-pr-dispatch-*.log 2>/dev/null > "$SMOKE_ART/dispatch.log" \
    || rm -f "$SMOKE_ART/dispatch.log"
  # the smoke branch: its remote head and every commit past the base, oldest first
  : > "$SMOKE_ART/commits.jsonl"
  if [ -n "$SMOKE_PR_HEAD" ]; then
    smoke_remote_sha "$SMOKE_PR_HEAD" && [ -n "$SMOKE_SHA" ] && printf '%s\n' "$SMOKE_SHA" > "$SMOKE_ART/remote-head.sha"
    smoke_fetch_branch "$SMOKE_PR_HEAD"
    base_ref="refs/remotes/origin/$SMOKE_BASE"
    smoke_git rev-list --reverse "$base_ref..refs/remotes/origin/$SMOKE_PR_HEAD" 2>/dev/null | while IFS= read -r sha; do
      smoke_git -c core.quotePath=false diff-tree --no-commit-id --name-only -r --root "$sha" 2>/dev/null \
        | jq -R . | jq -cs --arg sha "$sha" --arg au "$(smoke_git log -1 --format='%an <%ae>' "$sha")" \
            --argjson t "$(smoke_git log -1 --format=%ct "$sha")" --arg su "$(smoke_git log -1 --format=%s "$sha")" \
            '{sha: $sha, author: $au, committed_at: $t, subject: $su, files: .}' >> "$SMOKE_ART/commits.jsonl"
    done
  fi
  return 0
}

smoke_step_judge() {
  bash "$SMOKE_JUDGE" "$SMOKE_ART" > "$SMOKE_ART/judge.out" 2> "$SMOKE_ART/judge.err" </dev/null
  SMOKE_JUDGE_RC=$?
  case "$SMOKE_JUDGE_RC" in
    0) ;;
    1) SMOKE_JUDGE_REASONS="$(sed -n 's/^SMOKE_RESULT: FAIL //p' "$SMOKE_ART/judge.out" | tail -n 1)" ;;
    *) smoke_fail judge_unusable ;;
  esac
  return 0
}

# ---- clean-up (one path, from the EXIT trap) -----------------------------------------------------
smoke_branch_is_ours() {  # <branch> — the PR's head, created by this run, never the base
  [ -n "$1" ] && [ "$1" != "$SMOKE_BASE" ] && [ -f "$SMOKE_ART/remote-heads.before" ] \
    && ! awk -v r="refs/heads/$1" '$2 == r { f = 1 } END { exit f ? 0 : 1 }' "$SMOKE_ART/remote-heads.before"
}
smoke_new_branches() {  # sets SMOKE_NEW: remote branches absent from the pre-Supervisor snapshot (never the base)
  SMOKE_NEW=""
  [ -f "$SMOKE_ART/remote-heads.before" ] || return 1
  smoke_call "$SMOKE_ART/calls.stderr" smoke_git ls-remote --heads origin || return 1
  SMOKE_NEW="$(printf '%s\n' "$SMOKE_CALL_OUT" | awk -v base="refs/heads/$SMOKE_BASE" '
    NR == FNR { seen[$2] = 1; next }
    NF >= 2 && !($2 in seen) && $2 != base { sub(/^refs\/heads\//, "", $2); print $2 }' "$SMOKE_ART/remote-heads.before" -)"
}
# Pre-existing remote branches the run's clone itself pushed to, one per line (never the base): the
# clone's reflog has an "update by push" entry for its tracking ref, at another commit than the
# snapshot's. Only a push made from this clone writes that entry, so another lane's work never shows.
smoke_pushed_before() {
  local log
  [ -f "$SMOKE_ART/remote-heads.before" ] || return 1
  log="$(smoke_git log -g --remotes=origin --format='%H%x09%gs%x09%gD' 2>/dev/null)" || return 1
  printf '%s\n' "$log" | awk -F '\t' -v base="$SMOKE_BASE" '
    NR == FNR { if (split($0, h, /[ \t]+/) >= 2) before[h[2]] = h[1]; next }
    $2 == "update by push" { b = $3; sub(/@\{.*$/, "", b); sub(/^refs\/remotes\/origin\//, "", b); r = "refs/heads/" b
      if (b != base && (r in before) && before[r] != $1 && !(b in done)) { done[b] = 1; print b } }' "$SMOKE_ART/remote-heads.before" -
}
smoke_cnote() { SMOKE_CLEANUP_NOTES="${SMOKE_CLEANUP_NOTES:+$SMOKE_CLEANUP_NOTES
}$1"; }
smoke_cleanup_failed() { smoke_fail "cleanup_failed:$1"; }
smoke_lookup_failed() {  # [<branch>] — a clean-up lookup failed: reported, never read as "nothing to do"
  local b="${1:-}"
  case " $SMOKE_LOOKUP_FAILED " in *" ${b:-?} "*) return 0 ;; esac
  SMOKE_LOOKUP_FAILED="$SMOKE_LOOKUP_FAILED ${b:-?}"
  smoke_cnote "- PR: lookup FAILED — check ${SMOKE_SLUG:-the origin repo} for an open PR on ${b:-a branch new since remote-heads.before}"
  smoke_cleanup_failed "${b:-${SMOKE_SLUG:-origin}}"
}
smoke_left_over() {  # <branch> <why> — the run's leftover that it may not act on: reported once, never touched
  case " $SMOKE_LEFT $SMOKE_LOOKUP_FAILED " in *" $1 "*) return 0 ;; esac
  SMOKE_LEFT="$SMOKE_LEFT $1"
  smoke_cnote "- branch: $1 $2, so it and any PR on it were left as they are — check ${SMOKE_SLUG:-the origin repo} for an open PR on $1"
  smoke_cleanup_failed "$1"
}
smoke_cleanup() {
  local b url urls state head c rc pushed held="" done_b="" div="diverged from this run's local copy of it"
  [ -n "$SMOKE_CLONE" ] && [ -d "$SMOKE_CLONE/.git" ] || { SMOKE_CLEANUP_NOTES="- PR: none opened (no clone)"; smoke_rm_tmp; return 0; }
  if [ "$SMOKE_STARTED_SUP" = 1 ]; then
    # every branch new since the snapshot that the run holds (OWNERSHIP) — read before anything is deleted
    if smoke_new_branches; then
      for b in $SMOKE_NEW; do
        smoke_head_held "$b"; rc=$?
        case "$rc" in
          0) held="$held $b" ;;
          1) ;;
          # the adopted PR's head was verified when it was adopted (a drain may rewrite it since): cleaned below
          3) [ "$b" = "$SMOKE_PR_HEAD" ] || smoke_left_over "$b" "$div" ;;
          *) smoke_lookup_failed "$b" ;;
        esac
      done
    else
      smoke_lookup_failed "$SMOKE_SUP_BRANCH"
    fi
    # no adopted PR (stopped before, or SUPERVISOR_RESULT named another): an open same-repo PR heading
    # a branch the run holds, adopted only through the same ownership check
    if [ -z "$SMOKE_PR_URL" ]; then
      for b in $held; do
        if ! smoke_call "$SMOKE_ART/calls.stderr" gh pr list --repo "$SMOKE_SLUG" --head "$b" --state open --json url,headRefName,isCrossRepository \
           || ! printf '%s\n' "$SMOKE_CALL_OUT" | jq -e 'type == "array"' >/dev/null 2>&1; then
          smoke_lookup_failed "$b"; continue
        fi
        urls="$(printf '%s\n' "$SMOKE_CALL_OUT" | jq -r --arg b "$b" '.[] | select(.headRefName == $b and .isCrossRepository == false) | .url // empty' 2>/dev/null)"
        for url in $urls; do
          smoke_adopt_pr "$url"; rc=$?
          case "$rc" in 0) break 2 ;; 1) ;; 3) smoke_left_over "$b" "$div" ;; *) smoke_lookup_failed "$b" ;; esac
        done
      done
    fi
    # a pre-existing branch may be someone else's: the run's push to it is reported, never undone
    if pushed="$(smoke_pushed_before)"; then
      for b in $pushed; do
        [ "$b" = "$SMOKE_PR_HEAD" ] || smoke_left_over "$b" "existed before this run, which pushed to it"
      done
    else
      smoke_lookup_failed "$SMOKE_SUP_BRANCH"
    fi
  fi
  if [ -z "$SMOKE_PR_URL" ]; then
    [ -n "$SMOKE_LOOKUP_FAILED$SMOKE_LEFT" ] || smoke_cnote "- PR: none found for this run"
  else
    state=""
    smoke_call "$SMOKE_ART/calls.stderr" gh pr view "$SMOKE_PR_URL" --json state \
      && state="$(printf '%s\n' "$SMOKE_CALL_OUT" | jq -r '.state // empty' 2>/dev/null)"
    head="$SMOKE_PR_HEAD"
    c="Closed by scripts/smoke-routed-provider.sh: a smoke run's PR is never merged."
    if [ "$state" != OPEN ] && [ -n "$state" ]; then
      smoke_cnote "- PR: $SMOKE_PR_URL was already $state"
    elif smoke_call "$SMOKE_ART/calls.stderr" gh pr close "$SMOKE_PR_URL" --comment "$c"; then
      smoke_cnote "- PR: $SMOKE_PR_URL closed"
    else
      smoke_cnote "- PR: closing $SMOKE_PR_URL FAILED — close it by hand"
      smoke_cleanup_failed "$SMOKE_PR_URL"
    fi
    if [ -z "$head" ]; then
      smoke_cnote "- branch: the PR head is unknown, nothing deleted"
    elif [ "$SMOKE_HEAD_OURS" = 1 ]; then   # set by smoke_adopt_pr from smoke_branch_is_ours
      done_b="$head"
      if smoke_remote_sha "$head" && [ -z "$SMOKE_SHA" ]; then
        smoke_cnote "- branch: $head already gone"
      elif smoke_push_branch "$head" --delete "$head"; then
        smoke_cnote "- branch: $head deleted"
      else
        smoke_cnote "- branch: deleting $head FAILED (PR $SMOKE_PR_URL) — delete it by hand"
        smoke_cleanup_failed "$SMOKE_PR_URL"
      fi
    else
      smoke_cnote "- branch: $head kept — it existed before this run"
    fi
  fi
  # a branch the run holds and created, left on origin (no PR of this run heads it), is a failure too
  for b in $held; do
    [ "$b" != "$done_b" ] || continue
    case " $SMOKE_LOOKUP_FAILED $SMOKE_LEFT " in *" $b "*) continue ;; esac
    smoke_cnote "- branch: $b was created by this run and is left on ${SMOKE_SLUG:-origin} (no PR of this run heads it) — delete it by hand"
    smoke_cleanup_failed "$b"
  done
  smoke_rm_tmp
}
smoke_rm_tmp() {
  [ -n "$SMOKE_TMP" ] && [ -d "$SMOKE_TMP" ] || return 0
  rm -rf "$SMOKE_TMP" 2>/dev/null
  if [ -d "$SMOKE_TMP" ]; then smoke_cnote "- clone: removing $SMOKE_TMP FAILED — remove it by hand"
  else smoke_cnote "- clone: removed"; fi
}

smoke_finish() {
  local final rep ver commit
  [ "$SMOKE_FINISHED" = 1 ] && return 0
  SMOKE_FINISHED=1
  trap '' INT TERM
  if [ -n "$SMOKE_ACTIVE_PID" ]; then smoke_stop_group "$SMOKE_ACTIVE_PID"; SMOKE_ACTIVE_PID=""; fi
  # evidence and clean-up get their own budget, so a run that hit the time limit still cleans up
  SMOKE_DEADLINE=$(( $(date +%s) + SMOKE_CLEANUP_S )) SMOKE_WAIT_STEP=cleanup
  [ "$SMOKE_STARTED_SUP" = 1 ] && [ "$SMOKE_COLLECTED" = 0 ] && smoke_step_collect
  ver="unknown"; commit="unknown"
  if [ -n "$SMOKE_CLONE" ] && [ -d "$SMOKE_CLONE/.git" ]; then
    ver="$(jq -r '.version // "unknown"' "$SMOKE_CLONE/loomwright/.claude-plugin/plugin.json" 2>/dev/null)"
    commit="$(smoke_git rev-parse "refs/remotes/origin/$SMOKE_BASE" 2>/dev/null)"
  fi
  smoke_cleanup
  rm -f "$SMOKE_ART/.call.out" "$SMOKE_ART/.call.err"
  final="$SMOKE_JUDGE_REASONS${SMOKE_JUDGE_REASONS:+${SMOKE_FAILS:+ }}$SMOKE_FAILS"
  [ "$SMOKE_JUDGE_RC" = 0 ] || [ -n "$final" ] || final="step_failed:${SMOKE_STEP:-start}"
  rep="$SMOKE_ART/report.md"
  {
    if [ -s "$SMOKE_ART/judge.out" ]; then grep -v '^SMOKE_RESULT:' "$SMOKE_ART/judge.out"
    else printf '# Routed-provider smoke report\n\nThe judge did not run: the run stopped at step `%s`.\n\n' "${SMOKE_STEP:-start}"; fi
    echo "## Driver"
    echo
    echo "- provider: \`$SMOKE_PROVIDER\`, model: \`${SMOKE_MODEL:-none}\`"
    echo "- plugin under test: version ${ver:-unknown}, origin/$SMOKE_BASE at ${commit:-unknown}"
    echo "- drain termination_reason: $(cat "$SMOKE_ART"/dispatch-run/*.log 2>/dev/null | sed -n 's/.*termination_reason:[[:space:]]*\([A-Za-z0-9_:-]*\).*/\1/p' | tail -n 1 | grep . || echo 'not recorded')"
    echo "- order.log:"
    if [ -s "$SMOKE_ART/order.log" ]; then sed 's/^/  - /' "$SMOKE_ART/order.log"; else echo "  - (empty)"; fi
    printf '%s\n' "$SMOKE_CLEANUP_NOTES"
    echo "- driver reasons: ${SMOKE_FAILS:-none}"
    echo
    echo "Driver reasons are the closed list in the header of scripts/smoke-routed-provider.sh; judge reasons are the one in the header of scripts/smoke-routed-provider-judge.sh."
    echo
    if [ -z "$final" ]; then echo "SMOKE_RESULT: PASS"; else echo "SMOKE_RESULT: FAIL $final"; fi
  } > "$rep"
  cat "$rep"
  [ -z "$final" ] && exit 0
  exit 1
}
smoke_on_signal() {
  smoke_fail "interrupted:$1"
  exit 1
}

# ---- the live run ---------------------------------------------------------------------------------
mkdir -p "$SMOKE_ART" || smoke_usage "cannot create $SMOKE_ART"
SMOKE_ART="$(cd "$SMOKE_ART" && pwd -P)"
: > "$SMOKE_ART/order.log"
SMOKE_DEADLINE=$(( $(date +%s) + SMOKE_LIMIT_S ))
trap smoke_finish EXIT
trap 'smoke_on_signal INT' INT
trap 'smoke_on_signal TERM' TERM
for SMOKE_STEP in $SMOKE_STEPS; do
  smoke_time_left "$SMOKE_STEP" || break
  smoke_note "step $SMOKE_STEP"
  if ! "smoke_step_$SMOKE_STEP"; then
    [ -n "$SMOKE_FAILS" ] || smoke_fail "step_failed:$SMOKE_STEP"
    break
  fi
done
exit 0
