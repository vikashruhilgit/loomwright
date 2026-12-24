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
# NO-PR STOP (run automate-2026-12-17-202218, L27, 2026-12-24) — an independent block, checked after the scope hold
# (conditions 1–4 still apply): a lane parked `pause_reason: no_pr_stop` waits for someone to choose Defer or Drop. That
# choice was only prose, so a coordinator could end its turn on "there are no questions waiting on you" with the lane
# standing. The turn end is blocked naming the lane, its AUT-NOPR question (`lane-status --inbox`) and `lane-answer
# <lane_dir> no_pr_stop`. ONCE per stop and session: the block's own `[no-PR stop: <lane> <at>]` mark, or an ask-tool
# call with that header naming the lane, in the session's transcript means it was raised, so a coordinator that cannot
# ask, or whose owner is still thinking, is not sent back again. A host-woken session that holds no lock is not blocked:
# its host reads the same question from the inbox.
# WAVE CONFLICT (run automate-2026-12-09-005520, wave 5, 2026-12-14) — an independent block, checked after the scope
# hold and whatever the watcher's state (conditions 1–4 still apply): `wave-build` STOPPED merge_conflict and its
# conflict pack (`.supervisor/wave-conflict/<run_id>/manifest`) is still open, so the turn end is blocked naming the
# lane, its PR, the files and the two ways out — integrate it and run `wave-build --resolved`, or ask the owner ONE
# AUT-CONFLICT question — never a free-text report the owner has to act on (skills/automate-loop/lanes.md step 9).
# The live coordinator ended its session on such a report and the run sat paused, unseen, for an hour.
# HOST-WOKEN COORDINATOR (run automate-2026-12-09-005520, 2026-12-15): this block alone also applies when condition 3
# fails, to a main-thread session in the primary whose transcript opens with the `/automate` command for this run (or
# for no named run) while the run lock's holder is not running (`run-lock.sh liveness` = dead). A host that wakes the run
# in a fresh session per step end (Studio's kernel) never re-takes the lock, so condition 3 held for none of its
# sessions. The block is skipped while a wave-build is running (a live `<run_id>.wave-build.lock` holder, or a running
# background task naming wave-build: the `--resolved` build is already integrating it) and when the pack is not open (its
# manifest names no branch, or one that is no longer a local branch, so wave-build would not refuse).
# REFILL DUE (run automate-2026-12-17-202218, 2026-12-19) — an independent block, checked FIRST, before the run-lock
# checks, and whatever the watcher's state (conditions 1–2 still apply). A per-PR (`- wave_mode: off`) or single-lane
# (`- parallel: 1`) run frees a slot each time a lane closes out, and lanes.md "Per-PR mode" Refill says the same
# --resume refills it. That step was prose only: after L5's PR #1252 merged (06:49Z), seven woken coordinators in a
# row closed L5 out, relaunched L7, re-armed lane-wait and ended, with 2 of 5 lanes running while an item could
# start; nothing woke the run for over an hour. The coordinator here is either the run lock's own session
# (condition 3) or a main-thread session whose transcript opens with the `/automate` command naming the run
# (`--resume <run_id>`; Studio's kernel wakes each turn in a fresh session and holds no run lock, and this
# checkout had none at all; when another session holds a lock, only once `run-lock.sh liveness` reads it dead, as
# HOST-WOKEN requires), in a primary checkout (no `.supervisor/lane.json`). It blocks when the run is not done,
# the lane table holds fewer live rows than N, an unchecked Queue item holds no lane, and `lane-fill <rf> --starts`
# (read-only, the same reading fleet-closeout's `refill —` line uses) names at least one item that can start now.
# The cheap checks come first, so `lane-fill` runs only at a coordinator's turn end with a slot free; a paused or
# held run, or a free slot whose next item waits, prints no `start` line and is allowed.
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
# `.supervisor/wave-conflict/<run_id>/manifest`, the first 200 lines of the session's transcript (the whole of it only when a lane is stopped no_pr_stop), and (REFILL DUE,
# only with a slot free and an unplaced item) the read-only `lane-fill <rf> --starts`.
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
      ((.transcript_path // "") | tostring | gsub("[\u001f\n]"; "")),
      (if any((.background_tasks // [])[]?; ((.status // "running") == "running") and (tostring | test("lane-wait"))) then "1" else "0" end),
      (if any((.background_tasks // [])[]?; ((.status // "running") == "running") and (tostring | test("wave-build"))) then "1" else "0" end)
    ] | join("\u001f")' <<<"$IN" 2>/dev/null)" || allow
IFS="$(printf '\037')" read -r ACTIVE HAS_AGENT SID CWD TPATH BG_WAIT BG_WB <<<"$FIELDS"
[ "${ACTIVE:-1}" = 0 ] || allow
[ "${HAS_AGENT:-1}" = 0 ] || allow
[ -n "${SID:-}" ] || allow
[ -n "${CWD:-}" ] || CWD="${CLAUDE_PROJECT_DIR:-$PWD}"

# automate_args — the `<command-args>` text of the session's `/automate` slash command, from the first 200 lines of
# its transcript (`$TPATH`), as the SDK records it; exit 1 when the transcript is unreadable or opens with no
# `/automate`. HOST-WOKEN and REFILL DUE share it; each applies its own run-id rule to what it prints.
automate_args() {
  local c
  [ -n "${TPATH:-}" ] && [ -f "$TPATH" ] || return 1
  c="$(head -n 200 "$TPATH" 2>/dev/null | grep -m1 -oE '<command-name>/(loomwright:)?automate</command-name>[^<]*<command-args>[^<]*</command-args>')"
  [ -n "$c" ] || return 1
  c="${c#*<command-args>}"; printf '%s\n' "${c%</command-args>}"
}
# refill_due — the REFILL DUE block above: prints the block and exits when it holds, else returns (every read
# failure returns, so the checks below still run).
refill_due() {
  local root="" run="" rf ad table n live free cmd ids st k lmeta lowner lsid
  # a checkout root with no run directory returns after two stats (no git fork, the fast path below)
  if [ -d "$CWD/.supervisor/automate" ]; then root="$CWD"
  elif [ -e "$CWD/.git" ]; then return 0
  else root="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null)" || return 0; fi
  [ -n "$root" ] && [ -d "$root/.supervisor/automate" ] || return 0
  [ ! -e "$root/.supervisor/lane.json" ] || return 0          # a lane is never the coordinator
  lmeta="$root/.supervisor/run.lock/meta"
  if [ -f "$lmeta" ]; then
    lowner="$(awk -F'\t' '$1 == "owner" { v = $2 } END { print v }' "$lmeta" 2>/dev/null)"
    lsid="$(awk -F'\t' '$1 == "session_id" { v = $2 } END { print v }' "$lmeta" 2>/dev/null)"
    case "$lowner" in automate-lanes:*) [ -n "$lsid" ] && [ "$lsid" = "$SID" ] && run="${lowner#automate-lanes:}" ;; esac
  fi
  if [ -z "$run" ]; then
    # another session's lock: a transcript match names the coordinator only when that holder is dead (host_woken's
    # rule) — a second `/automate --resume` the live holder refused would race the live coordinator's own refill
    if [ -f "$lmeta" ]; then
      [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/run-lock.sh" ] || return 0
      [ "$(bash "$HOOK_DIR/run-lock.sh" liveness --root "$root" 2>/dev/null </dev/null)" = dead ] || return 0
    fi
    cmd="$(automate_args)" || return 0
    ids="$(printf '%s\n' "$cmd" | grep -oE 'automate-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}([^0-9A-Za-z-]|$)' | grep -oE 'automate-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}' | sort -u)"
    [ -n "$ids" ] && [ "$(printf '%s\n' "$ids" | awk 'END { print NR }')" = 1 ] || return 0
    run="$ids"
  fi
  case "$run" in ''|.*|*/*|*[!A-Za-z0-9._-]*) return 0 ;; esac
  ad="$root/.supervisor/automate"; rf="$ad/$run.md"; table="$ad/$run.lanes"
  [ -f "$rf" ] && [ -f "$table" ] || return 0
  grep -qE '^## Status:[[:space:]]*running([^A-Za-z0-9_]|$)' "$rf" 2>/dev/null || return 0
  n="$(awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next }
       c && /^-[[:space:]]*parallel:[[:space:]]*[0-9]+/ { v = $0; sub(/^-[[:space:]]*parallel:[[:space:]]*/, "", v); sub(/[^0-9].*/, "", v); print v; exit }' "$rf" 2>/dev/null)"
  case "$n" in ''|*[!0-9]*|0*) return 0 ;; esac
  if [ "$n" != 1 ]; then
    awk '/^## / { c = ($0 ~ /^## Run Config[[:space:]]*$/); next } c && /^-[[:space:]]*wave_mode:[[:space:]]*off([^A-Za-z0-9_]|$)/ { f = 1 } END { exit !f }' "$rf" 2>/dev/null || return 0
  fi
  live="$(awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ && $8 != "removed" && $8 != "abandoned" { k++ } END { print k + 0 }' "$table" 2>/dev/null)"
  free=$((n - ${live:-0})); [ "$free" -gt 0 ] || return 0
  # an unchecked Queue item that no live lane row holds (a removed or abandoned row, a deferred lane's included, holds
  # none: lane-fill's own lane-of skips them); a Queue line is read as plan-waves reads it (a trailing # comment and
  # blanks dropped)
  awk -F'\t' 'FNR == NR { if ($1 ~ /^L[0-9][0-9]?$/ && $8 != "removed" && $8 != "abandoned") held[$3] = 1; next }
       /^## / { q = ($0 ~ /^## Queue[[:space:]]*$/); next }
       q && /^- \[ \] / { i = substr($0, 7); sub(/[ \t]+#.*$/, "", i); sub(/[ \t]+$/, "", i); if (!(i in held)) { f = 1; exit } } END { exit !f }' "$table" "$rf" 2>/dev/null || return 0
  [ -n "$HOOK_DIR" ] && [ -r "$LANES_SH" ] || return 0
  st="$(bash "$LANES_SH" lane-fill "$rf" --starts 2>/dev/null </dev/null | sed -n 's/^lane-fill: start //p')"
  [ -n "$st" ] || return 0
  k="$(printf '%s\n' "$st" | awk 'END { print NR }')"
  REASON="$k item(s) of $run can start now in a free lane and hold no lane: $(printf '%s\n' "$st" | paste -sd ',' - | sed 's/,/, /g') (running $live of $n lanes). Refill before you end the turn (skills/automate-loop/lanes.md \"Per-PR mode\" Refill): run bash ${HOOK_DIR}/automate-helpers.sh plan-waves $rf --max $n, the usage-budget fit, then lane-create and lane-launch --owner-command '<the owner's command>' for each item named here (lane-create refuses one that has a live lane or is deferred), then bash $LANES_SH lane-fill $rf --write, and re-arm lane-wait. If a lane-create or lane-launch refuses, report its line instead; then end the turn."
  OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || return 0
  [ -n "$OUT" ] || return 0
  printf '%s\n' "$OUT"
  exit 0
}
refill_due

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
RUN="${OWNER#automate-lanes:}"
case "$RUN" in ''|.*|*/*|*[!A-Za-z0-9._-]*) allow ;; esac
# COORD=1: this session is the lock's own (condition 3). Otherwise only the WAVE CONFLICT block below may still apply,
# to a HOST-WOKEN coordinator: a host that resumes the run in a fresh session per wake (Studio's kernel) never re-takes
# the run lock, so its session_id stays the long-dead first coordinator's and condition 3 never held for any of them
# (run automate-2026-12-09-005520, 2026-12-15: four woken coordinators, none blocked, the pack sat open).
COORD=0
[ -n "$LOCK_SID" ] && [ "$LOCK_SID" = "$SID" ] && COORD=1
WCP="$ROOT/.supervisor/wave-conflict/$RUN"
[ "$COORD" = 1 ] || [ -f "$WCP/manifest" ] || allow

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
# stop_raised <lane> <stopped at> — 0 when this session was already sent back for that stop, or already asked it: its
# transcript holds this hook's own `[no-PR stop: <lane> <at>]` mark, or an ask-tool call with header AUT-NOPR naming the
# lane (its input is the only place that header stands unescaped: a command that printed the inbox is quoted text, with
# escaped quotes). An unreadable transcript ⇒ 1.
stop_raised() {
  [ -n "${TPATH:-}" ] && [ -r "$TPATH" ] || return 1
  grep -qF -- "[no-PR stop: $1 $2]" "$TPATH" 2>/dev/null && return 0
  grep -qE "(^|[^A-Za-z0-9])$1([^A-Za-z0-9]|\$)" <<<"$(grep -E '"header": ?"AUT-NOPR"' "$TPATH" 2>/dev/null)"
}
SH_ANY=""   # some lane parks scope_hold or no_pr_stop (a cheap grep; the readers below decide)
while IFS="$TAB" read -r lane path _item run _rest; do
  case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
  grep -qE '^- pause_reason: *(scope_hold|no_pr_stop)' "$path/.supervisor/automate/$run.md" 2>/dev/null && { SH_ANY=1; break; }
done < "$TABLE"
if [ "$COORD" = 1 ] && [ -n "$SH_ANY" ] && [ -n "$HOOK_DIR" ] && [ -r "$LANES_SH" ] && . "$LANES_SH" >/dev/null 2>&1 && command -v _lanes_scope_held >/dev/null 2>&1; then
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
  STOPPED=""
  if command -v _lanes_stop_held >/dev/null 2>&1; then
    while IFS="$TAB" read -r lane _path at; do
      [ -n "$lane" ] || continue
      stop_raised "$lane" "$at" || STOPPED="$STOPPED${STOPPED:+ }[no-PR stop: $lane $at]"
    done <<<"$(_lanes_stop_held "$TABLE" 2>/dev/null)"
  fi
  if [ -n "$STOPPED" ]; then
    REASON="A --parallel lane (a separate copy of the repo that works on one item alongside others) stopped with no PR and nobody has been asked whether to defer or drop its item: $STOPPED. Read its AUT-NOPR question with bash $LANES_SH lane-status $RF --inbox and ask it as ONE structured question with those exact labels (Defer / Drop), never as text in your closing message; record the answer with lane-answer <lane_dir> no_pr_stop --owner-command '<cmd>' (skills/automate-loop/lanes.md \"no_pr_stop\"). Never choose for the owner. When you cannot ask, leave it: the inbox holds the question, and your closing message names it as waiting. The other lanes go on. Then end the turn."
    OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || allow
    [ -n "$OUT" ] || allow
    printf '%s\n' "$OUT"
    exit 0
  fi
fi

# host_woken — 0 when this non-lock session is a coordinator of $RUN a host woke: the lock's holder is not running
# (run-lock.sh liveness, THE liveness rule) AND the session's own transcript opens with the `/automate` command whose
# arguments name this run (or no run: a bare `/automate` / `--resume`). Any read failure ⇒ 1 (allow).
host_woken() {
  local lv cmd ids
  [ -n "$HOOK_DIR" ] && [ -r "$HOOK_DIR/run-lock.sh" ] || return 1
  lv="$(bash "$HOOK_DIR/run-lock.sh" liveness --root "$ROOT" 2>/dev/null </dev/null)" || return 1
  [ "$lv" = dead ] || return 1
  cmd="$(automate_args)" || return 1
  ids="$(printf '%s\n' "$cmd" | grep -oE 'automate-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}')"
  [ -z "$ids" ] || [ "$ids" = "$RUN" ] || return 1
  return 0
}
# pack_pending — 0 when the open pack is still the coordinator's to act on: it records a branch that is still a local
# branch (wave-build's own conflict_pack_open condition, the same predicate as automate-next-step's
# ns_wave_conflict_json; a stale or branch-less pack is not open) and no wave-build is running — a
# live holder of `<run_id>.wave-build.lock` or a running background wave-build is the `--resolved` build already
# integrating it, so blocking would only ask for a second one
pack_pending() {
  local b h
  b="$(awk -F'\t' '$1 == "branch" { print substr($0, 8); exit }' "$WCP/manifest" 2>/dev/null)"
  [ -n "$b" ] && git -C "$ROOT" rev-parse -q --verify "refs/heads/$b" >/dev/null 2>&1 || return 1
  [ "${BG_WB:-0}" = 1 ] && return 1
  h="$(awk 'NR == 1 { print $1 }' "$AD/$RUN.wave-build.lock/holder" 2>/dev/null)"
  case "$h" in ''|*[!0-9]*) ;; *) kill -0 "$h" 2>/dev/null && return 1 ;; esac
  return 0
}
if [ "$COORD" = 0 ]; then
  [ -f "$WCP/manifest" ] && pack_pending && host_woken || allow
fi
if [ -f "$WCP/manifest" ] && pack_pending; then
  WC="$(awk -F'\t' '$1 == "lane" && !l { l = $2 } $1 == "branch" && !b { b = $2 } $1 == "pr" && !p { p = $2 } $1 == "file" || $1 == "generated" { f = f (f ? ", " : "") $2 }
    END { printf "%s PR #%s: %s\t%s", l, p, f, b }' "$WCP/manifest" 2>/dev/null)"
  WCB="${WC##*'	'}"; WC="${WC%'	'*}"
  REASON="wave-build STOPPED on a merge conflict in $RUN ($WC) and its conflict pack is still open: $WCP. Integrate it: edit each file under $WCP/files/ to keep both lanes' changes, then run bash ${HOOK_DIR:+$HOOK_DIR/}automate-wave.sh wave-build $RF${WCB:+ --wave-branch $WCB} --resolved as a BACKGROUND command. Only when you cannot resolve it safely, ask the owner ONE question with header AUT-CONFLICT (Resolve with my note / Keep parked) (skills/automate-loop/lanes.md step 9). Never end the turn on a free-text report of the conflict; once the owner answered Keep parked, end the turn."
  OUT="$(jq -n -c --arg r "$REASON" '{decision: "block", reason: $r}' 2>/dev/null)" || allow
  [ -n "$OUT" ] || allow
  printf '%s\n' "$OUT"
  exit 0
fi
[ "$COORD" = 1 ] || allow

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
