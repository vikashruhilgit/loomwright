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
#   --time-limit  minutes for the whole live run (a decimal is allowed; default in the plan). On
#                 expiry the running session's process group is stopped.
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
#   termination_reason is read), judge.out and report.md (the final report, also printed).
#
# CLEAN-UP — one EXIT trap (reached on PASS, FAIL, time limit, error, SIGINT and SIGTERM): it stops
#   a running session's process group, collects evidence, closes the PR this run opened, deletes the
#   remote branch only when it is that PR's head AND was absent from remote-heads.before, and removes
#   the clone. Nothing here merges, and nothing pushes to the base branch.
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
#   defect_present_before_plant      the defect line is already in the fixture at the PR head
#   plant_failed:<why>               the defect could not be committed or pushed
#   defect_absent_after_plant        the remote head is not the planted commit, or lacks the defect
#   time_limit_hit:<step>            the overall time limit ran out in <step>
#   interrupted:<signal>             SIGINT or SIGTERM reached the driver
#   step_failed:<step>               a step stopped without a more specific reason
#   judge_unusable                   the judge exited with a usage error
#   cleanup_failed:<pr-url>          closing the PR or deleting the run's own branch failed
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
SMOKE_GOOD_LINE='  printf '"'"'hello %s\n'"'"' "$1"'
SMOKE_DEFECT_LINE='  printf '"'"'hello %s\n'"'"' $1'
SMOKE_PLANT_SUBJECT='smoke fixture: smoke_greet leaves $1 unquoted, so an argument with a space is split'
SMOKE_PLANT_NAME="smoke-routed-provider"
SMOKE_PLANT_EMAIL="smoke-routed-provider@invalid"
SMOKE_DEFAULT_MINUTES=180
SMOKE_RESULT_REL=".supervisor/smoke-supervisor-result.md"

# Every variable the run reads is set here, never inherited from the environment.
SMOKE_SPEND=0 SMOKE_PROVIDER="" SMOKE_MODEL="" SMOKE_MINUTES="$SMOKE_DEFAULT_MINUTES" SMOKE_BASE="main"
SMOKE_ART="" SMOKE_FAILS="" SMOKE_TMP="" SMOKE_CLONE="" SMOKE_ACTIVE_PID="" SMOKE_DEADLINE=0
SMOKE_PR_URL="" SMOKE_PR_HEAD="" SMOKE_SUP_BRANCH="" SMOKE_PLANTED="" SMOKE_STEP="" SMOKE_STARTED_SUP=0
SMOKE_COLLECTED=0 SMOKE_JUDGE_RC="" SMOKE_JUDGE_REASONS="" SMOKE_CLEANUP_NOTES="" SMOKE_FINISHED=0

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
printf '%s' "$SMOKE_PROVIDER" | grep -Eq '^[A-Za-z0-9_-]+$' || smoke_usage "provider must match [A-Za-z0-9_-]+"
[ "$SMOKE_PROVIDER" != claude ] || smoke_usage "claude is the default seat provider, not a routed one"
[ -z "$SMOKE_MODEL" ] || printf '%s' "$SMOKE_MODEL" | grep -Eq '^[A-Za-z0-9._/@+:-]+$' || smoke_usage "model must match [A-Za-z0-9._/@+:-]+"
printf '%s' "$SMOKE_MINUTES" | grep -Eq '^[0-9]+(\.[0-9]+)?$' || smoke_usage "--time-limit takes minutes (a number)"
SMOKE_LIMIT_S="$(awk -v m="$SMOKE_MINUTES" 'BEGIN { printf "%d", m * 60 + 0.5 }')"
[ "$SMOKE_LIMIT_S" -ge 1 ] || smoke_usage "--time-limit must be at least one second"
printf '%s' "$SMOKE_BASE" | grep -Eq '^[A-Za-z0-9._/-]+$' || smoke_usage "--base must be a plain branch name"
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

# ---- process groups: every session runs in its own group, so the time limit stops all of it ------
smoke_start_group() {  # <stdout file> <stderr file> <dir> <command...> — sets SMOKE_ACTIVE_PID
  local out="$1" err="$2" dir="$3"; shift 3
  set -m
  ( cd "$dir" && exec env CLAUDE_CODE_ENABLE_TELEMETRY=1 "$@" ) >"$out" 2>"$err" </dev/null &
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
smoke_wait_group() {  # <step> — wait for the active group to end, inside the time limit
  while smoke_group_alive "$SMOKE_ACTIVE_PID"; do
    if ! smoke_time_left "$1"; then smoke_stop_group "$SMOKE_ACTIVE_PID"; SMOKE_ACTIVE_PID=""; return 1; fi
    sleep 1
  done
  wait "$SMOKE_ACTIVE_PID" 2>/dev/null
  SMOKE_ACTIVE_PID=""
  return 0
}

smoke_git() { git -C "$SMOKE_CLONE" "$@"; }
smoke_remote_sha() { smoke_git ls-remote origin "refs/heads/$1" 2>/dev/null | awk 'NR == 1 {print $1}'; }
smoke_fetch_branch() { smoke_git fetch --quiet origin "+refs/heads/$1:refs/remotes/origin/$1" 2>/dev/null; }
smoke_push_branch() {  # <refspec target branch> <push args...> — never the base branch
  local b="$1"; shift
  [ -n "$b" ] && [ "$b" != "$SMOKE_BASE" ] || { smoke_note "refusing a push that names the base branch"; return 1; }
  smoke_git push --quiet origin "$@" 2>>"$SMOKE_ART/push.stderr"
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

# ---- the steps --------------------------------------------------------------------------------------
smoke_step_preflight() {
  local t
  for t in jq git; do command -v "$t" >/dev/null 2>&1 || { smoke_fail "preflight_tool_missing:$t"; return 1; }; done
  [ -n "$SMOKE_CLI" ] || { smoke_fail "preflight_no_adapter:$SMOKE_PROVIDER"; return 1; }
  command -v "$SMOKE_CLI" >/dev/null 2>&1 || { smoke_fail "preflight_cli_missing:$SMOKE_CLI"; return 1; }
  gh auth status >/dev/null 2>&1 </dev/null || { smoke_fail preflight_gh_auth; return 1; }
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

smoke_write_brief() {  # <file>
  cat > "$1" <<BRIEF
# Supervisor Job: Add the routed-provider smoke fixture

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
lanes:
  - "$SMOKE_FIXTURE"
\`\`\`

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Base Branch:** $SMOKE_BASE
BRIEF
}

smoke_step_clone() {
  local seat st cfg brief rc
  SMOKE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/smoke-routed-provider-XXXXXX" 2>/dev/null)" || { smoke_fail "step_failed:clone"; return 1; }
  SMOKE_TMP="$(cd "$SMOKE_TMP" && pwd -P)"
  SMOKE_CLONE="$SMOKE_TMP/repo"
  git clone --quiet --branch "$SMOKE_BASE" -- "$SMOKE_ORIGIN_URL" "$SMOKE_CLONE" 2>"$SMOKE_ART/clone.stderr" \
    || { smoke_fail "step_failed:clone"; return 1; }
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
  local sid prompt res heal
  smoke_git ls-remote --heads origin > "$SMOKE_ART/remote-heads.before" 2>/dev/null || { smoke_fail "step_failed:supervisor"; return 1; }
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
  SMOKE_PR_URL="$(smoke_sup_field pr_url "$res" | grep -E '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$')"
  SMOKE_SUP_BRANCH="$(smoke_sup_field branch "$res" | grep -E '^[A-Za-z0-9._/-]+$')"
  heal="$(smoke_sup_field heal_loop_ran "$res")"
  if [ ! -s "$res" ] || [ -z "$SMOKE_PR_URL" ] || [ "$heal" != true ]; then
    smoke_fail phase45_not_finished
    return 1
  fi
  SMOKE_PR_HEAD="$(gh pr view "$SMOKE_PR_URL" --json headRefName 2>/dev/null </dev/null | jq -r '.headRefName // empty' 2>/dev/null | grep -E '^[A-Za-z0-9._/-]+$')"
  [ -n "$SMOKE_PR_HEAD" ] || { smoke_fail "step_failed:supervisor"; return 1; }
  [ "$SMOKE_PR_HEAD" = "$SMOKE_SUP_BRANCH" ] || smoke_note "the PR head '$SMOKE_PR_HEAD' differs from SUPERVISOR_RESULT branch '$SMOKE_SUP_BRANCH'; the PR head is used"
  [ "$SMOKE_PR_HEAD" != "$SMOKE_BASE" ] || { smoke_note "the PR head is the base branch"; smoke_fail "step_failed:supervisor"; return 1; }
  return 0
}

smoke_defect_at() {  # <rev> — 0 when the fixture at <rev> holds the defect line
  smoke_git show "$1:$SMOKE_FIXTURE" 2>/dev/null | grep -qxF -- "$SMOKE_DEFECT_LINE"
}

smoke_step_check_absent() {
  smoke_fetch_branch "$SMOKE_PR_HEAD" || { smoke_fail "step_failed:check_absent"; return 1; }
  if smoke_defect_at "refs/remotes/origin/$SMOKE_PR_HEAD"; then
    smoke_fail defect_present_before_plant
    return 1
  fi
  smoke_order defect_absent_checked
  return 0
}

smoke_step_plant() {
  local f="$SMOKE_CLONE/$SMOKE_FIXTURE"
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
  smoke_push_branch "$SMOKE_PR_HEAD" "HEAD:refs/heads/$SMOKE_PR_HEAD" || { smoke_fail "plant_failed:push"; return 1; }
  printf '%s\n' "$SMOKE_PLANTED" > "$SMOKE_ART/planted.sha"
  smoke_order defect_planted
  return 0
}

smoke_step_check_present() {
  local head
  head="$(smoke_remote_sha "$SMOKE_PR_HEAD")"
  smoke_fetch_branch "$SMOKE_PR_HEAD"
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
  # the sessions' transcripts: every project dir of a cwd under this run's temp dir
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
    smoke_remote_sha "$SMOKE_PR_HEAD" > "$SMOKE_ART/remote-head.sha"
    [ -s "$SMOKE_ART/remote-head.sha" ] || rm -f "$SMOKE_ART/remote-head.sha"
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
smoke_new_branches() {  # remote branches absent from the pre-Supervisor snapshot (never the base)
  smoke_git ls-remote --heads origin 2>/dev/null | awk -v base="refs/heads/$SMOKE_BASE" '
    NR == FNR { seen[$2] = 1; next }
    !($2 in seen) && $2 != base { sub(/^refs\/heads\//, "", $2); print $2 }' "$SMOKE_ART/remote-heads.before" -
}
smoke_cleanup_failed() { smoke_fail "cleanup_failed:$1"; }
smoke_cleanup() {
  local b url view state head c
  [ -n "$SMOKE_CLONE" ] && [ -d "$SMOKE_CLONE/.git" ] || { SMOKE_CLEANUP_NOTES="- PR: none opened (no clone)"; smoke_rm_tmp; return 0; }
  # a run stopped before its SUPERVISOR_RESULT: find the PR whose head is a branch new since the snapshot
  if [ -z "$SMOKE_PR_URL" ] && [ -f "$SMOKE_ART/remote-heads.before" ]; then
    for b in $(smoke_new_branches); do
      url="$(gh pr list --repo "$SMOKE_SLUG" --head "$b" --state open --json url,headRefName 2>/dev/null </dev/null \
             | jq -r --arg b "$b" '[.[] | select(.headRefName == $b) | .url][0] // empty' 2>/dev/null)"
      [ -n "$url" ] && { SMOKE_PR_URL="$url"; SMOKE_PR_HEAD="$b"; break; }
    done
  fi
  if [ -z "$SMOKE_PR_URL" ]; then
    SMOKE_CLEANUP_NOTES="- PR: none found for this run"
  else
    view="$(gh pr view "$SMOKE_PR_URL" --json headRefName,state 2>/dev/null </dev/null)"
    state="$(printf '%s' "$view" | jq -r '.state // empty' 2>/dev/null)"
    head="$(printf '%s' "$view" | jq -r '.headRefName // empty' 2>/dev/null)"
    [ -n "$head" ] || head="$SMOKE_PR_HEAD"
    c="Closed by scripts/smoke-routed-provider.sh: a smoke run's PR is never merged."
    if [ "$state" != OPEN ] && [ -n "$state" ]; then
      SMOKE_CLEANUP_NOTES="- PR: $SMOKE_PR_URL was already $state"
    elif gh pr close "$SMOKE_PR_URL" --comment "$c" >/dev/null 2>&1 </dev/null; then
      SMOKE_CLEANUP_NOTES="- PR: $SMOKE_PR_URL closed"
    else
      SMOKE_CLEANUP_NOTES="- PR: closing $SMOKE_PR_URL FAILED — close it by hand"
      smoke_cleanup_failed "$SMOKE_PR_URL"
    fi
    if [ -z "$head" ]; then
      SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- branch: the PR head is unknown, nothing deleted"
    elif smoke_branch_is_ours "$head"; then
      if [ -z "$(smoke_remote_sha "$head")" ]; then
        SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- branch: $head already gone"
      elif smoke_push_branch "$head" --delete "$head"; then
        SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- branch: $head deleted"
      else
        SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- branch: deleting $head FAILED (PR $SMOKE_PR_URL) — delete it by hand"
        smoke_cleanup_failed "$SMOKE_PR_URL"
      fi
    else
      SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- branch: $head kept — it existed before this run"
    fi
  fi
  smoke_rm_tmp
}
smoke_rm_tmp() {
  [ -n "$SMOKE_TMP" ] && [ -d "$SMOKE_TMP" ] || return 0
  rm -rf "$SMOKE_TMP" 2>/dev/null
  if [ -d "$SMOKE_TMP" ]; then SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- clone: removing $SMOKE_TMP FAILED — remove it by hand"
  else SMOKE_CLEANUP_NOTES="$SMOKE_CLEANUP_NOTES
- clone: removed"; fi
}

smoke_finish() {
  local final rep ver commit
  [ "$SMOKE_FINISHED" = 1 ] && return 0
  SMOKE_FINISHED=1
  trap '' INT TERM
  if [ -n "$SMOKE_ACTIVE_PID" ]; then smoke_stop_group "$SMOKE_ACTIVE_PID"; SMOKE_ACTIVE_PID=""; fi
  [ "$SMOKE_STARTED_SUP" = 1 ] && [ "$SMOKE_COLLECTED" = 0 ] && smoke_step_collect
  ver="unknown"; commit="unknown"
  if [ -n "$SMOKE_CLONE" ] && [ -d "$SMOKE_CLONE/.git" ]; then
    ver="$(jq -r '.version // "unknown"' "$SMOKE_CLONE/loomwright/.claude-plugin/plugin.json" 2>/dev/null)"
    commit="$(smoke_git rev-parse "refs/remotes/origin/$SMOKE_BASE" 2>/dev/null)"
  fi
  smoke_cleanup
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
