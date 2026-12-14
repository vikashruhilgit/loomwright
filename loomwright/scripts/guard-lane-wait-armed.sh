#!/usr/bin/env bash
# guard-lane-wait-armed.sh — Stop hook: the `/automate --parallel` coordinator cannot end a turn with
# its lane watcher disarmed (lane-guardrails part 1).
#
# WHY: a lane that needs the owner records its question and exits; only the COORDINATOR session (the
# one that typed `/automate --parallel`) can relay it. `automate-lanes.sh lane-wait` is the token-free
# watcher whose exit wakes the coordinator, and the coordinator must RE-ARM it after every event
# (skills/automate-loop/SKILL.md §14 per-wave step 8). That re-arm was prose only: when the model
# forgot it, lane questions sat unseen (wave W3, 2026-10-11: 22–24 min waits). This hook makes the
# forgotten re-arm visible at the one moment it matters — the coordinator's turn end.
#
# CONTRACT: `type: command` Stop hook; ALWAYS exits 0; prints exactly ONE JSON object on stdout:
#   {}                                            allow (the default, and every error path)
#   {"decision":"block","reason":"…"}             the documented Stop block shape (docs/HOOKS.md
#                                                 "Command-validator decision shape"); the runtime
#                                                 feeds `reason` back as the next instruction
# It BLOCKS only when ALL hold:
#   1. the payload's continuation flag is not true (a turn already continued by a Stop block is never
#      blocked again, so this hook cannot loop);
#   2. the payload has no top-level `agent_type` (a plain main thread — an agent / lane session is never
#      the coordinator; docs/HOOKS.md "Stop payload identity");
#   3. the payload `cwd` (or its git toplevel) holds `.supervisor/run.lock` owned by
#      `automate-lanes:<run_id>` whose recorded `session_id` EQUALS the payload `session_id` — only the
#      coordinator session is ever nudged; every other session working in the repo is allowed;
#   4. `<run_id>.lanes` exists and `<run_id>.md` does not read `## Status: done`;
#   5. some lane is LIVE (its quick state is in `_LANES_WAIT_LIVE`, automate-lanes.d/status.sh — the
#      very set lane-wait uses, read from there, never restated) OR holds an unanswered question that lane-wait
#      has not yet reported (its `question <lane> <id>` key is absent from `<run_id>.lane-wait-seen`;
#      a REPORTED question is the coordinator's to relay, and re-blocking on it would ping-pong: the
#      re-armed watcher exits idle at once when no lane is live);
#   6. no live lane-wait: the marker `<run_id>.lane-wait.pid` is absent, or its pid fails `kill -0`, or
#      `ps -ww -o command=` of that pid does not name both `lane-wait` and the run id (pid reuse), AND
#      no running `background_tasks[]` entry mentions `lane-wait` (the watcher was just launched and has
#      not written its marker yet). On that path the marker is re-read once after 0.1 s.
# SCOPE HOLD (lane-scope-regate Part B) — an independent block, checked first and whatever the watcher's state
# (conditions 1–4 still apply): a lane whose run file parks `pause_reason: scope_hold` with no `scope re-gate` line
# after its last `scope_hold —` line (no recorded `lane-scope-decide` decision) holds before its Supervisor phase
# until the coordinator decides, and lane-wait reports that state only once — so the turn end is blocked naming the
# lane(s) and `lane-scope-check`. Read through automate-lanes.sh's _lanes_scope_held (scope.sh), only after a cheap
# grep finds a scope_hold run file; a serialized lane (its scope_wait recorded) is decided and never blocks.
# A hold the driver parked on requirement drift (its last line `scope_hold — requirement drift|unreadable …`, read as
# text — no fetch) is named again as the AUT-DRIFT question the coordinator owes; the block itself is the same.
# WAVE CONFLICT (run automate-2026-12-09-005520, wave 5, 2026-12-14) — an independent block, checked after the scope
# hold and whatever the watcher's state (conditions 1–4 still apply): `wave-build` STOPPED merge_conflict and its
# conflict pack (`.supervisor/wave-conflict/<run_id>/manifest`) is still open, so the turn end is blocked naming the
# lane, its PR, the files and the two ways out — integrate it and run `wave-build --resolved`, or ask the owner ONE
# AUT-CONFLICT question — never a free-text report the owner has to act on (skills/automate-loop/lanes.md step 9).
# The live coordinator ended its session on such a report and the run sat paused, unseen, for an hour.
# The lane states come from `_lanes_quick_state` (automate-lanes.d/status.sh, sourced through
# automate-lanes.sh): the lane table, lane process liveness (`lanes_proc_alive`), the lane inbox and —
# for a dead lane whose question was just answered — the last lines of its stream log only; no gh, no ci-slot, no full `lane-status` reconcile —
# so the hook stays fast at every turn end of every session.
#
# FAIL SAFE: this is a reminder, not a correctness gate (a wedged main thread is worse than a missed
# nudge): missing jq, an unparseable payload, an unreadable lock / table, a missing automate-lanes.sh —
# every one prints `{}`. The `|| true` on its hooks.json leaf is therefore correct (CLAUDE.md "Plugin
# Hooks"): it never blocks through its exit code.
#
# Writes nothing. Reads: the payload, `.supervisor/run.lock/meta`, `.supervisor/automate/<run_id>.{md,
# lanes,lane-wait.pid,lane-wait-seen,<lane>.answer-pending.json}`, each lane's `.supervisor/inbox/`,
# `.supervisor/wave-conflict/<run_id>/manifest`.
set -u

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || HOOK_DIR=""
LANES_SH="${HOOK_DIR:+$HOOK_DIR/}automate-lanes.sh"

allow() { printf '{}\n'; exit 0; }

command -v jq >/dev/null 2>&1 || allow
IN="$(cat 2>/dev/null)" || allow
[ -n "$IN" ] || allow

# One parse: the continuation flag, agent_type presence, session_id, cwd, a running background lane-wait.
# Fields are joined with US (0x1f), never a tab: IFS whitespace would merge an EMPTY field into the next.
FIELDS="$(jq -r 'if type != "object" then error("not an object") else . end
  | [ (if .stop_hook_active == true then "1" else "0" end),
      (if (has("agent_type") and .agent_type != null and .agent_type != "") then "1" else "0" end),
      ((.session_id // "") | tostring | gsub("[\u001f\n]"; "")),
      ((.cwd // "") | tostring | gsub("[\u001f\n]"; "")),
      (if any((.background_tasks // [])[]?; ((.status // "running") == "running") and (tostring | test("lane-wait"))) then "1" else "0" end)
    ] | join("\u001f")' <<<"$IN" 2>/dev/null)" || allow
IFS="$(printf '\037')" read -r ACTIVE HAS_AGENT SID CWD BG_WAIT <<<"$FIELDS"
[ "${ACTIVE:-1}" = 0 ] || allow
[ "${HAS_AGENT:-1}" = 0 ] || allow
[ -n "${SID:-}" ] || allow
[ -n "${CWD:-}" ] || CWD="${CLAUDE_PROJECT_DIR:-$PWD}"

# The coordinator's checkout: the cwd itself, else the cwd's git toplevel. Fast path: a cwd that IS a
# checkout root (it holds `.git`) with no run lock is allowed after two stats — no git fork.
ROOT=""
if [ -f "$CWD/.supervisor/run.lock/meta" ]; then
  ROOT="$CWD"
elif [ -e "$CWD/.git" ]; then
  allow
else
  top="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null)" || allow
  [ -n "$top" ] && [ -f "$top/.supervisor/run.lock/meta" ] || allow
  ROOT="$top"
fi
META="$ROOT/.supervisor/run.lock/meta"
OWNER="$(awk -F'\t' '$1 == "owner" { v = $2 } END { print v }' "$META" 2>/dev/null)" || allow
LOCK_SID="$(awk -F'\t' '$1 == "session_id" { v = $2 } END { print v }' "$META" 2>/dev/null)" || allow
case "$OWNER" in automate-lanes:*) ;; *) allow ;; esac
[ -n "$LOCK_SID" ] && [ "$LOCK_SID" = "$SID" ] || allow
RUN="${OWNER#automate-lanes:}"
case "$RUN" in ''|.*|*/*|*[!A-Za-z0-9._-]*) allow ;; esac

AD="$ROOT/.supervisor/automate"
RF="$AD/$RUN.md"; TABLE="$AD/$RUN.lanes"; MARK="$AD/$RUN.lane-wait.pid"; SEEN="$AD/$RUN.lane-wait-seen"
[ -f "$TABLE" ] && [ -r "$TABLE" ] || allow
grep -qE '^## Status:[[:space:]]*done([^A-Za-z0-9_]|$)' "$RF" 2>/dev/null && allow

# watcher_live — the marker names a live process that is a lane-wait for this run.
watcher_live() {
  local p cmd
  p="$(awk 'NR == 1 { print $1 }' "$MARK" 2>/dev/null)"
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$p" 2>/dev/null || return 1
  cmd="$(ps -ww -o command= -p "$p" 2>/dev/null)"
  case "$cmd" in *lane-wait*"$RUN"*|*"$RUN"*lane-wait*) return 0 ;; esac
  return 1
}
TAB="$(printf '\t')"
SH_ANY=""
while IFS="$TAB" read -r lane path _item run _rest; do
  case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
  grep -q '^- pause_reason: *scope_hold' "$path/.supervisor/automate/$run.md" 2>/dev/null && { SH_ANY=1; break; }
done < "$TABLE"
if [ -n "$SH_ANY" ] && [ -n "$HOOK_DIR" ] && [ -r "$LANES_SH" ] && . "$LANES_SH" >/dev/null 2>&1 && command -v _lanes_scope_held >/dev/null 2>&1; then
  HELD="$(_lanes_scope_held "$TABLE" 2>/dev/null)"
  UNDEC="$(printf '%s\n' "$HELD" | awk -F'\t' '$4 == 0 { printf "%s%s", (n++ ? ", " : ""), $1 }')"
  DRIFT="$(printf '%s\n' "$HELD" | awk -F'\t' '$4 == 0 && ($6 == "drift" || $6 == "unreadable") { printf "%s%s", (n++ ? ", " : ""), $1 }')"
  if [ -n "$UNDEC" ]; then
    REASON="A --parallel lane is held before its Supervisor phase (scope_hold) with no scope re-gate decision: $UNDEC. Run bash $LANES_SH lane-scope-check <lane_dir> for each, then lane-scope-decide continue when it is clear with no widening; otherwise its LP-SCOPE / AUT-OVERLAP question — or ONE AUT-DRIFT question (Revise / Continue anyway / Defer) when its requirement changed, where an unreadable requirement refuses continue — is listed by lane-status --inbox: relay it to the owner and record the answer with lane-answer <lane_dir> scope_hold --owner-command '<cmd>', or, when you cannot ask, leave it there for the owner (skills/automate-loop/lanes.md \"Scope re-gate\"), then end the turn."
    [ -z "$DRIFT" ] || REASON="$REASON Held on requirement drift (AUT-DRIFT): $DRIFT."
    OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || allow
    [ -n "$OUT" ] || allow
    printf '%s\n' "$OUT"
    exit 0
  fi
fi

WCP="$ROOT/.supervisor/wave-conflict/$RUN"
if [ -f "$WCP/manifest" ]; then
  WC="$(awk -F'\t' '$1 == "lane" && !l { l = $2 } $1 == "branch" && !b { b = $2 } $1 == "pr" && !p { p = $2 } $1 == "file" || $1 == "generated" { f = f (f ? ", " : "") $2 }
    END { printf "%s PR #%s: %s\t%s", l, p, f, b }' "$WCP/manifest" 2>/dev/null)"
  WCB="${WC##*'	'}"; WC="${WC%'	'*}"
  REASON="wave-build STOPPED on a merge conflict in $RUN ($WC) and its conflict pack is still open: $WCP. Integrate it: edit each file under $WCP/files/ to keep both lanes' changes, then run bash ${HOOK_DIR:+$HOOK_DIR/}automate-wave.sh wave-build $RF${WCB:+ --wave-branch $WCB} --resolved as a BACKGROUND command. Only when you cannot resolve it safely, ask the owner ONE question with header AUT-CONFLICT (Resolve with my note / Keep parked) (skills/automate-loop/lanes.md step 9). Never end the turn on a free-text report of the conflict; once the owner answered Keep parked, end the turn."
  OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || allow
  [ -n "$OUT" ] || allow
  printf '%s\n' "$OUT"
  exit 0
fi

watcher_live && allow
[ "${BG_WAIT:-0}" = 1 ] && allow

# Reuse lane-wait's own definitions: _LANES_WAIT_LIVE, lanes_proc_alive, _lanes_quick_state,
# _lanes_pending_questions.
[ -n "$HOOK_DIR" ] && [ -r "$LANES_SH" ] || allow
# shellcheck source=automate-lanes.sh
. "$LANES_SH" >/dev/null 2>&1 || allow
command -v _lanes_quick_state >/dev/null 2>&1 && command -v _lanes_pending_questions >/dev/null 2>&1 || allow
LIVE_SET="$(jq -r '.[]' <<<"${_LANES_WAIT_LIVE:-[]}" 2>/dev/null)"
[ -n "$LIVE_SET" ] || allow

NL="$(printf '\nx')"; NL="${NL%x}"
STATES=""; NEED=0; QNOTE=""
while IFS="$TAB" read -r lane path _item _run pid st _sid ts _rest; do
  case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
  s="$(_lanes_quick_state "$path" "$pid" "$st" "$ts" "$AD/$RUN.$lane.answer-pending.json" 2>/dev/null)"
  [ -n "$s" ] || continue
  if grep -qxF -- "$s" <<<"$LIVE_SET"; then
    NEED=1; STATES="$STATES${STATES:+, }$lane $s"
  fi
  # Every unanswered question lane-wait has not reported yet (removed / abandoned lanes never count).
  case "$ts" in removed|abandoned) continue ;; esac
  # The same pending set lane-wait reports (automate-lanes.sh's one reader, superseded questions excluded).
  while IFS= read -r qid; do
    [ -n "$qid" ] || continue
    grep -qxF -- "question $lane $qid" "$SEEN" 2>/dev/null && continue
    NEED=1
    case ", $STATES" in *", $lane "*) ;; *) STATES="$STATES${STATES:+, }$lane $s" ;; esac
    QNOTE="$QNOTE${QNOTE:+; }$lane $qid"
  done <<EOF
$(_lanes_pending_questions "$path/.supervisor/inbox")
EOF
done < "$TABLE"
[ "$NEED" = 1 ] || allow

# Last look: a watcher launched in the same breath as this turn end may not have written its marker yet.
sleep 0.1
watcher_live && allow

REASON="A --parallel wave is live ($RUN: $STATES) and no lane-wait watcher is running — the owner would not see a lane's question."
[ -n "$QNOTE" ] && REASON="$REASON A lane question is pending and unrelayed ($QNOTE) — relay it to the owner first (bash $LANES_SH lane-status $RF --inbox)."
REASON="$REASON Arm it as a BACKGROUND command: bash $LANES_SH lane-wait $RF (SKILL §14 step 8), then end the turn."
OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || allow
[ -n "$OUT" ] || allow
printf '%s\n' "$OUT"
exit 0
