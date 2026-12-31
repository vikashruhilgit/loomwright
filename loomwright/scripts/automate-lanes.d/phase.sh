# ==================================================================================================
# Phase sessions (automate-speed/09, fresh session per phase). By default `/automate` runs each phase of
# a Queue item — `launch-pad` (the brief), `supervisor` (implement + Phase 4.5), `drain` (the owned
# `/review-pr --until-mergeable`) — as its OWN headless session in the run's checkout. The
# session reads its inputs from disk and writes its result block to a sidecar; a question it asks reaches
# the coordinator through the relay hook (defer + resume), exactly like a lane's.
#
#   phase-check                  READ-ONLY, one line, exit 0: `phase-check: ok` | `phase-check: unavailable
#                                — <reason>` (jq missing; no claude on PATH; no pinnable permission regime).
#                                Fail CLOSED: anything it cannot read is `unavailable`.
#   phase-launch <runfile> <phase> --owner-command '<cmd>' --coordinator-session <sid> -- <phase prompt>
#                                detached launch. Launch authority as lane-launch: no owner command ⇒
#                                `phase-launch: BLOCKED — <phase> — no owner command — need the owner`, exit 3,
#                                no process; no pinnable regime ⇒ BLOCKED exit 3; already running ⇒ refused
#                                exit 1. No admission hold: a phase session replaces inline work, it adds none.
#   phase-wait <runfile> <phase> [--timeout S]   blocks at most S seconds (default 540, below the Bash tool's
#                                600 s cap) and prints ONE line: `phase-wait: done — session <sid> result
#                                <sidecar>` (exit 0: the process exited with a `"type":"result"` line) |
#                                `phase-wait: running — session <sid>` (exit 3: call again) | `phase-wait:
#                                question — <tool_use_id> <question file>` (exit 5: deferred on the ask-user tool)
#                                | `phase-wait: died — <reason>` (exit 6: `.died` marker, no result line, a
#                                deferral with no recorded question, or no result sidecar — a fresh launch
#                                removes the previous one, so a stale sidecar never reads as this one's). A died
#                                phase is not "nothing happened": the driver still runs its fallbacks on the
#                                died report (the Launch Pad pending-brief diff; the Supervisor open-PR check)
#   phase-answer <runfile> <phase> <tool_use_id> --owner-command '<cmd>' [--answered-by <who>] [--answer <label> [--note-file <path>] |
#        --answers-file <path>]   (neither flag: stdin {"answers":{…},"note":"…"}; the flags exactly as lane-answer's,
#                                --answered-by too: the phase session is told who answered, or that it is not known)
#                                validates as lane-answer does (the question's own labels only — a typed `other`
#                                answer is lane-answer's alone; a note alone refused), writes the answer file,
#                                resumes the SAME session with `--resume`, returns; the caller goes back to
#                                phase-wait. No owner command ⇒ BLOCKED exit 3, nothing written.
#
# Phase dir (<phase> ∈ launch-pad | supervisor | drain): <checkout>/.supervisor/automate/<run_id>.phase/<phase>/
#   stream.log  stdin.json  .died  session  pid (<pid>\t<lstart>)  offset (stream.log size at the last spawn)
#   coordinator (the coordinator's session id, re-used by the resume)  inbox/questions/  inbox/answers/
# Sidecars (named here, written by the phase session itself, validated by the driver): <run_id>.launch-pad-
# result.md · <run_id>.supervisor-result.md · <run_id>.review-heal-result.md, beside the run file.
#
# Spawn: the lane's own nohup `_lane-run` wrapper and flag list (_lanes_claude_flags: LANE_ALLOWED_TOOLS,
# LANE_DISALLOWED_FIXED + the base-branch pushes, LANE_SYS, the strict-connector flag with the checkout's
# phase_mcp_servers set passed inline — a missing name noted in stream.log, a malformed setting refused by name
# with no process), cwd = the run's checkout, plus `--settings`
# carrying ONLY the relay hook (PreToolUse + PermissionRequest on the ask-user tool → `automate-lanes.sh
# relay-hook`) — nothing is written into the checkout's settings files. Env: the lane spawn's (background-wait
# ceiling 0; the host's runtime-identity vars and LOOMWRIGHT_HOLDER_PID unset), plus LOOMWRIGHT_PHASE_DIR=
# <phase dir> (relay-hook routes the question there) and LOOMWRIGHT_RUN_LOCK_SESSION_ID=<coordinator sid>
# (run-lock.sh acquire re-enters the coordinator's lock instead of parking run_lock_held; release never matches on it). A lane spawn strips both.
# When the run file's `## Run Config` carries `claim_holder:` (pr-claim 03, in scope only) the env also carries
# LOOMWRIGHT_CLAIM_HOLDER set to it, so the session's drain and its fix workers write the PR as the run's holder.
# Every phase session also carries the two spawn markers (usage budget A5) as NAME=VALUE env words: LOOMWRIGHT_UNATTENDED
# (its kind) and LOOMWRIGHT_RUN_ID (the coordinator run's id) — _lanes_phase_marks. Its subagents inherit them.

# _lanes_phase_ctx <runfile> <phase> <subcmd> — sets PH_* or dies (exit 1) naming why.
_lanes_phase_ctx() {
  local rf="${1:-}" ph="${2:-}" sub="$3" d
  [ -n "$rf" ] && [ -n "$ph" ] || die "$sub: usage: $sub <runfile> <phase> … (phase: launch-pad | supervisor | drain)"
  case "$ph" in launch-pad|supervisor|drain) ;; *) die "$sub: unknown phase '$ph' (launch-pad | supervisor | drain)" ;; esac
  [ -f "$rf" ] || die "$sub: no run file: $rf"
  d="$(cd "$(dirname "$rf")" 2>/dev/null && pwd -P)" || die "$sub: cannot read the run file's directory: $rf"
  case "$d" in */.supervisor/automate) ;; *) die "$sub: not a run file under .supervisor/automate/: $rf" ;; esac
  PH_RUN="$(basename "$rf" .md)"
  case "$PH_RUN" in ''|.*|*[!A-Za-z0-9_.-]*) die "$sub: unsafe run id in $rf" ;; esac
  [ "$(basename "$rf")" = "$PH_RUN.md" ] || die "$sub: not a .md run file: $rf"
  PH_SUB="$sub"; PH_PHASE="$ph"; PH_AUTO="$d"; PH_CO="$(dirname "$(dirname "$d")")"
  PH_DIR="$d/$PH_RUN.phase/$ph"; PH_LOG="$PH_DIR/stream.log"; PH_DIED="$PH_DIR/.died"
  case "$ph" in
    launch-pad) PH_SIDECAR="$d/$PH_RUN.launch-pad-result.md" ;;
    supervisor) PH_SIDECAR="$d/$PH_RUN.supervisor-result.md" ;;
    drain) PH_SIDECAR="$d/$PH_RUN.review-heal-result.md" ;;
  esac
}

# _lanes_phase_alive — 0 only for a VERIFIED live phase wrapper: the recorded pid lives, its `ps -o lstart=`
# equals the recorded start, and its command line is this script's `_lane-run <checkout> <phase stream.log>`
# (the log path tells one phase from another and from the checkout's own lane process).
_lanes_phase_alive() {
  local pid="" st="" cur
  [ -f "$PH_DIR/pid" ] || return 1
  IFS="$(printf '\t')" read -r pid st < "$PH_DIR/pid"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  command -v ps >/dev/null 2>&1 || return 0   # cannot verify ⇒ treat as alive (callers are gates)
  cur="$(ps -o lstart= -p "$pid" 2>/dev/null | _trim_ws)"
  [ -n "$cur" ] || return 1
  [ "$cur" = "$(printf '%s' "$st" | _trim_ws)" ] || return 1
  _lanes_phase_cmd "$pid"
}
# _lanes_phase_cmd <pid> — 0 when that process runs this phase's wrapper command line (checkout + stream log).
_lanes_phase_cmd() {
  case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
  case "$(ps -ww -o command= -p "$1" 2>/dev/null)" in *"automate-lanes.sh _lane-run $PH_CO $PH_LOG "*) return 0 ;; esac
  return 1
}

# ---- ending a stopped lane's phase sessions (lane-remove --stop, and the lane's TERMed _lane-run wrapper) ----
# _lanes_phase_at <checkout> <run_id> <phase> — sets PH_CO PH_DIR PH_LOG (what _lanes_phase_alive reads); 1 = no phase dir.
_lanes_phase_at() {
  PH_CO="$1"; PH_DIR="$1/.supervisor/automate/$2.phase/$3"; PH_LOG="$PH_DIR/stream.log"; [ -d "$PH_DIR" ]
}
# _lanes_phase_is <pid file line> — _lanes_phase_alive for exactly that recorded process: a phase launched since then
# has another line, so a signal meant for the old one never follows the file to the new one.
_lanes_phase_is() { [ "$(sed -n 1p "$PH_DIR/pid" 2>/dev/null)" = "$1" ] && _lanes_phase_alive; }

# _lanes_phases_live <lane_dir> <run_id> — `<phase>\t<pid>` per live phase session of the lane's run. With no `ps` a
# recorded phase reads live (_lanes_phase_alive), and so does one whose command line matches while its start time does
# not (`ps` prints that time in the caller's language and time zone): the caller is a gate that deletes the clone, so it
# refuses on either. Signalling needs the full proof (_lanes_phases_end).
_lanes_phases_live() (
  local co ph pid
  co="$(cd "${1:-}" 2>/dev/null && pwd -P)" || return 0
  case "${2:-}" in ''|.*|*[!A-Za-z0-9_.-]*) return 0 ;; esac
  for ph in launch-pad supervisor drain; do
    _lanes_phase_at "$co" "$2" "$ph" || continue
    pid="$(sed -n 1p "$PH_DIR/pid" 2>/dev/null | cut -f1)"
    if _lanes_phase_alive || _lanes_phase_cmd "$pid"; then printf '%s\t%s\n' "$ph" "$pid"; fi
  done
  return 0
)

# _lanes_phases_end <lane_dir> <run_id> — end every phase session of the lane's run that passes the proof (the recorded
# pid, its start time, its command line: never a name pattern), and print `<phase>\t<pid>` for each one signalled.
# ONLY once the lane's driver has ended: a live driver would start the phase again. Each phase is read twice, the second
# time under its launch lock, so a phase-launch that already holds it has recorded its process by then. Nothing is
# deleted: the phase dir, its log and the clone stay, and the lane can be continued. Exit 1 while one still reads live
# (it survived, or it could not be proven, and then it was not signalled).
# Limits: a phase-launch that outlives the driver and has not taken that lock yet starts its phase afterwards; and a
# phase whose wrapper alone was KILLed leaves a session that only its proc-registry.sh entry names. The same holds for
# the lane's own wrapper: KILLed alone, its driver reads ended while the session runs on, and lane-remove removes the lane.
_lanes_phases_end() (
  local co ph lk rec n
  co="$(cd "${1:-}" 2>/dev/null && pwd -P)" || return 0
  case "${2:-}" in ''|.*|*[!A-Za-z0-9_.-]*) return 0 ;; esac
  if command -v ps >/dev/null 2>&1; then
    for ph in launch-pad supervisor drain; do
      _lanes_phase_at "$co" "$2" "$ph" || continue
      lk=0
      for n in 1 2; do
        [ "$n" = 1 ] || { _lt_lock "$PH_DIR/launch" && lk=1; }
        rec="$(sed -n 1p "$PH_DIR/pid" 2>/dev/null)"
        _lanes_phase_is "$rec" || continue
        _lanes_stop_wrapper "${rec%%"$(printf '\t')"*}" _lanes_phase_is "$rec"
        printf '%s\t%s\n' "$ph" "${rec%%"$(printf '\t')"*}"
      done
      [ "$lk" = 0 ] || _lt_unlock "$PH_DIR/launch"
    done
  fi
  [ -z "$(_lanes_phases_live "$co" "$2")" ]
)

# ---- live reading for lane-status (status-read.sh _lanes_lane_json): a running lane's phase session and PR ----
# _lanes_pick_ts <runfile> — the time of the run file's last dated `picked` `## Progress` line, or nothing.
_lanes_pick_ts() {
  [ -f "${1:-}" ] || return 0
  awk '/^## / { sec = $0; next }
    sec == "## Progress" && /^- [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z picked / { t = substr($0, 3, 20) }
    END { if (t != "") print t }' "$1" 2>/dev/null
}

# _lanes_live_phase <lane_dir> <run_id> — `<phase>\t<session id>` for the lane's VERIFIED live phase session
# (drain, then supervisor, then launch-pad: _lanes_phase_alive — the recorded pid lives with its recorded start
# and runs `_lane-run <checkout> <that phase's stream.log>`), the session id from the phase dir's `session`
# file (empty when not cached yet). Prints nothing when no phase session runs or nothing can be read — and with
# no `ps`, which _lanes_phase_alive's gate callers read as alive: an observer never names an unverified phase.
_lanes_live_phase() (
  local co ph sid
  command -v ps >/dev/null 2>&1 || return 0
  co="$(cd "${1:-}" 2>/dev/null && pwd -P)" || return 0
  case "${2:-}" in ''|.*|*[!A-Za-z0-9_.-]*) return 0 ;; esac
  for ph in drain supervisor launch-pad; do
    if _lanes_phase_at "$co" "$2" "$ph" && _lanes_phase_alive 2>/dev/null; then
      sid="$(sed -n 1p "$PH_DIR/session" 2>/dev/null | tr -cd 'A-Za-z0-9_-')"
      printf '%s\t%s' "$ph" "$sid"; return 0
    fi
  done
  return 0
)

# _lanes_session_branch <state.md> <session id> — `## Session`'s `branch:` when that section's `session_id`
# equals <session id> (the live phase session's: the state is this item's), else nothing. Never a guess: no
# id, another session's state, or no branch line ⇒ nothing.
_lanes_session_branch() {
  [ -n "${2:-}" ] && [ -f "${1:-}" ] || return 0
  awk -v want="$2" '/^## / { sec = $0; next }
    sec == "## Session" && /^- session_id:/ { v = $0; sub(/^- session_id:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); id = v }
    sec == "## Session" && /^- branch:/ { v = $0; sub(/^- branch:[ \t]*/, "", v); sub(/[ \t]+$/, "", v); b = v }
    END { if (id == want && b != "" && b != "-" && b != "null") printf "%s", b }' "$1" 2>/dev/null | tr -d '\r'
}

# _lanes_checked_out_branch <lane_dir> — the branch checked out in the lane clone, or nothing: a detached HEAD, the
# clone's base branch (the ONE resolver, wave.sh _lanes_base_of; `main`/`master` too), an unresolvable base (fail
# SAFE: the item's branch cannot be told from the base) or an unreadable clone.
_lanes_checked_out_branch() {
  local b base
  b="$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null)" || return 0
  case "$b" in ''|main|master) return 0 ;; esac
  base="$(_lanes_base_of "$1" 2>/dev/null)" && [ -n "$base" ] || return 0
  [ "$b" = "$base" ] && return 0
  printf '%s' "$b"
}

# _lanes_clone_branch <lane_dir> <live phase> — _lanes_checked_out_branch while the lane's supervisor or drain phase
# session runs there (the Supervisor checks the item's feature branch out in the clone); nothing for any other phase.
# The state.md branch comes first; this covers a reader whose state.md carries none (the repo
# copy — build-state.sh projects `branch:` into the host state dir only).
_lanes_clone_branch() {
  case "${2:-}" in supervisor|drain) _lanes_checked_out_branch "$1" ;; esac
}

# _lanes_live_pr <lane_dir> <lanes_root> <lane> <branch> <pick_ts> — `<url>\t<createdAt>` of the newest PR
# whose head is <branch> (`gh pr list --head <branch> --state all`, run in the lane clone, through $LANES_GH)
# created at or after <pick_ts>; nothing when there is none, gh fails, or anything is unreadable. A PR from
# before the pick (a previous attempt on a reused branch name) never counts. Cached in
# `<lanes_root>/<lane>.live-pr` (`<branch>\t<pick_ts>\t<fetched epoch>\t<url>\t<createdAt>`): a found PR is
# reused for the same branch and pick (it does not go away); a miss is re-asked after
# LOOMWRIGHT_LANES_LIVE_PR_TTL_S seconds (default 60), so a polling client costs one gh call a minute per lane.
_lanes_live_pr() {
  local path="$1" root="$2" lane="$3" br="$4" pick="$5" cf now ttl cb cp cfe cu cc j row pe
  [ -n "$br" ] && [ -n "$pick" ] && [ -d "$path" ] || return 0
  case "$br" in -*|*[!A-Za-z0-9._/-]*) return 0 ;; esac
  pe="$(_lanes_epoch "$pick")" || return 0
  cf="$root/$lane.live-pr"; now="$(date -u +%s)"
  ttl="${LOOMWRIGHT_LANES_LIVE_PR_TTL_S:-60}"; case "$ttl" in ''|*[!0-9]*) ttl=60 ;; esac
  if [ -f "$cf" ] && IFS="$(printf '\t')" read -r cb cp cfe cu cc < "$cf" && [ "$cb" = "$br" ] && [ "$cp" = "$pick" ]; then
    case "$cu" in https://*) printf '%s\t%s' "$cu" "$cc"; return 0 ;; esac
    case "$cfe" in ''|*[!0-9]*) ;; *) [ $((now - cfe)) -lt "$ttl" ] && return 0 ;; esac
  fi
  j="$(cd "$path" && "$LANES_GH" pr list --head "$br" --state all --json url,createdAt --limit 20 2>/dev/null </dev/null)" || return 0
  row="$(jq -r --argjson pe "$pe" 'if type == "array" then
      [.[] | select((.url | type) == "string" and (.url | startswith("https://")) and (.createdAt | type) == "string")
       | . + {e: (.createdAt | try fromdateiso8601 catch null)} | select(.e != null and .e >= $pe)]
      | sort_by(.e) | last | if . == null then "" else "\(.url)\t\(.createdAt)" end
    else error("not a list") end' <<<"$j" 2>/dev/null)" || return 0
  { printf '%s\t%s\t%s\t%s\n' "$br" "$pick" "$now" "$row" > "$cf.tmp.$$" && mv -f "$cf.tmp.$$" "$cf"; } 2>/dev/null || rm -f "$cf.tmp.$$" 2>/dev/null
  [ -n "$row" ] && printf '%s' "$row"
  return 0
}

# The live reading (_lanes_timeline's <live JSON> — null/absent ⇒ none): while a lane runs, its run file learns its
# step and PR only when a phase session hands back to the driver (run automate-2026-12-09-005520 L7: "Build ·
# INIT", no PR, from the Supervisor phase's start at 09:34Z, while PR #1173 opened at 12:52Z and Phase 4.5 ran
# 3+ hours). {phase, session_id, pr, pr_created_at}: `phase` is the VERIFIED live phase session
# (launch-pad / supervisor / drain, _lanes_phase_alive) and reaches its step (Plan / Build / Drain) undated;
# `session_id` is that phase session's id, and a state whose `## Session` `session_id` equals it is this
# item's, trusted like the lane's own (the phase session, not the lane driver, runs the Supervisor); `pr` is
# the PR `gh pr list --head <branch>` found for the item's branch, a dated Heal start at `pr_created_at` when
# that is at or after the pick (the same rule as `pr_created`).
#
# _lanes_live_merge <lane state> <lane_dir> <lanes_root> <lane> <run_id> <runfile> <state sup dir> <run-file PR> <run-file
# branch> — `<live JSON>\t<pr>\t<pr_source>\t<branch>` for _lanes_lane_json: the live reading (_lanes_live_json) for
# a `running` lane, else `null`; the run file's PR (source run_file), else the live one (source live), else `-`; the
# run file's branch, else the live one, else `-` (the caller's _lanes_dash empties a `-`).
_lanes_live_merge() {
  local lv=null pr="${8:-}" br="${9:-}" src=- lpr
  [ "${1:-}" = running ] && lv="$(_lanes_live_json "$2" "$3" "$4" "$5" "$6" "$7" "$pr" "$br")"
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$lv" || lv=null
  if [ -n "$pr" ]; then src=run_file
  else lpr="$(jq -r '.pr // empty' <<<"$lv" 2>/dev/null)"; case "$lpr" in https://*) pr="$lpr"; src=live ;; esac; fi
  [ -n "$br" ] || br="$(jq -r '.branch // empty' <<<"$lv" 2>/dev/null)"
  printf '%s\t%s\t%s\t%s' "$(jq -c . <<<"$lv" 2>/dev/null || echo null)" "${pr:--}" "$src" "${br:--}"
}

# _lanes_live_json <lane_dir> <lanes_root> <lane> <run_id> <runfile> <state sup dir> <run-file PR> <run-file branch>
# — the timeline's live reading for a RUNNING lane: {phase, session_id, branch, pr, pr_created_at}, or `null`
# when no phase session runs. `branch` is the run file's, else the Supervisor state's `## Session` branch when
# that state is the live phase session's; `pr` is looked up (_lanes_live_pr) only while the run file has none.
_lanes_live_json() {
  local path="$1" root="$2" lane="$3" run="$4" rf="$5" tsup="$6" rpr="$7" rbr="$8" lp ph="" sid="" br pr="" pc="" row
  lp="$(_lanes_live_phase "$path" "$run")"
  [ -n "$lp" ] || { printf 'null'; return 0; }
  IFS="$(printf '\t')" read -r ph sid <<<"$lp"
  br="$rbr"; [ -n "$br" ] || br="$(_lanes_session_branch "$tsup/state.md" "$sid")"
  [ -n "$br" ] || br="$(_lanes_clone_branch "$path" "$ph")"
  if [ -z "$rpr" ] && [ -n "$br" ]; then
    row="$(_lanes_live_pr "$path" "$root" "$lane" "$br" "$(_lanes_pick_ts "$rf")")"
    [ -n "$row" ] && IFS="$(printf '\t')" read -r pr pc <<<"$row"
  fi
  jq -n -c --arg ph "$ph" --arg sid "$sid" --arg br "$br" --arg pr "$pr" --arg pc "$pc" \
    'def n: if . == "" then null else . end; {phase: $ph, session_id: ($sid | n), branch: ($br | n), pr: ($pr | n), pr_created_at: ($pc | n)}' 2>/dev/null \
    || printf 'null'
}

# _lanes_phase_last_result — the last `"type":"result"` line written since the last spawn's offset.
_lanes_phase_last_result() {
  local off; off="$(cat "$PH_DIR/offset" 2>/dev/null)"; case "$off" in ''|*[!0-9]*) off=0 ;; esac
  tail -c +"$((off + 1))" "$PH_LOG" 2>/dev/null | grep '^{' | jq -c -R 'fromjson? | select(.type == "result")' 2>/dev/null | tail -1
}

# _lanes_phase_sid — the phase session's id: the cached `session` file, else (lazily) the `system/init` line
# written to the stream log since the last spawn's offset, cached once found. The launch-time wait
# (_lanes_await_init) is bounded, and a session's init line follows its SessionStart hooks, so it can land after
# that window; reading the log here is what keeps phase-wait's running line from saying `unknown` for the whole
# phase. Prints nothing while the log holds no init line yet.
_lanes_phase_sid() {
  local s off
  s="$(sed -n 1p "$PH_DIR/session" 2>/dev/null)"
  if [ -z "$s" ]; then
    off="$(cat "$PH_DIR/offset" 2>/dev/null)"; case "$off" in ''|*[!0-9]*) off=0 ;; esac
    s="$(_lanes_scan_init "$PH_LOG" "$off")"; case "$s" in *[!A-Za-z0-9_-]*) s="" ;; esac
    [ -n "$s" ] && { printf '%s\n' "$s" > "$PH_DIR/session.tmp.$$" && mv "$PH_DIR/session.tmp.$$" "$PH_DIR/session"; } 2>/dev/null
  fi
  [ -n "$s" ] && printf '%s\n' "$s"
  return 0
}

# _lanes_phase_marks — sets the caller's ph_kind and ph_run (the spawn markers, usage budget A5). ph_kind: `launch-pad`
# for the Launch Pad phase, `automate` for supervisor and drain (the fix-now re-drain is a drain launch). ph_run: the
# COORDINATOR run's id from durable state — the run file's own id, except inside a lane (the checkout carries
# .supervisor/lane.json), where it is lane.json's parent_run_id (a lane's run file is its own, the coordinator's is
# the parent's), read through the lane context's own validation (_lane_ctx, in a subshell so no LN_* global is
# set here); a lane.json it refuses, or an unsafe id, falls back to the run file's id. Never the inherited env.
_lanes_phase_marks() {
  local p=""
  case "$PH_PHASE" in launch-pad) ph_kind=launch-pad ;; *) ph_kind=automate ;; esac
  ph_run="$PH_RUN"
  if [ -e "$PH_CO/.supervisor/lane.json" ]; then
    p="$(_lane_ctx "$PH_CO" && printf '%s' "$LN_PARENT")" || p=""
    case "$p" in ''|.*|*[!A-Za-z0-9_.-]*) ;; *) ph_run="$p" ;; esac
  fi
  return 0
}

# _lanes_phase_spawn <prompt|''> <session_id|''> <verb> <label> <coordinator sid> — the detached launch
# (caller holds the phase launch lock and passed every gate).
_lanes_phase_spawn() {
  local prompt="$1" sid="$2" verb="$3" label="$4" csid="$5" settings in pid st off i s ch ph_kind ph_run
  settings="$(jq -n -c --arg h "bash \"$SELF\" relay-hook" \
    '[{matcher: "AskUserQuestion", hooks: [{type: "command", command: $h}]}] as $r | {hooks: {PreToolUse: $r, PermissionRequest: $r}}')" || return 1
  _lanes_claude_flags "$PH_CO" "$PH_LOG" || { echo "$PH_SUB: refused — $PH_PHASE — $LN_FLAGS_WHY"; return 1; }
  local -a flags=("${LN_FLAGS[@]}" --settings "$settings")
  # the drain session reviews and heals a PR: it loads the user's settings only, never the checkout's project
  # settings files (--settings above still carries the relay hook, --plugin-dir still loads the plugin);
  # the strict MCP flag already rides LN_FLAGS (one literal, pinned by part 10). launch-pad / supervisor and lanes: unchanged
  [ "$PH_PHASE" = drain ] && flags+=(--setting-sources user)
  [ -n "$sid" ] && flags+=(--resume "$sid")
  local -a envu=(-u CLAUDECODE -u CLAUDE_PID -u LOOMWRIGHT_HOLDER_PID)   # a coordinator's holder pin never reaches a phase session
  # the run's PR claim holder (pr-claim 03): the run file's `claim_holder:` as one more NAME=VALUE env word, after
  # every -u (none ⇒ the env is today's); the claim adapter's other settings travel by plain inheritance
  ch="$(_lanes_rc_claim_holder "$PH_AUTO/$PH_RUN.md")"
  [ -n "$ch" ] && envu+=("LOOMWRIGHT_CLAIM_HOLDER=$ch")
  # host mode, a lane checkout: the lane's OWN host state dir (_lanes_host_state: the recorded one, from any
  # coordinator session), never a coordinator's; unresolvable ⇒ refused. Not a lane ⇒ the env is today's
  local hs; hs="$(_lanes_host_state "$PH_CO" 1)" || { echo "$PH_SUB: refused — $PH_PHASE — host_state_dir_unavailable: $hs"; return 1; }
  _lanes_host_state_seed "$PH_CO" "$hs"   # its state.md current before the phase starts (common.sh)
  [ -n "$hs" ] && envu+=("LOOMWRIGHT_HOST_STATE_DIR=$hs")
  # the spawn markers (usage budget A5), two more NAME=VALUE words after every -u: the session's kind and the
  # COORDINATOR run's id, read from durable state, never from this launcher's inherited env (_lanes_phase_marks)
  _lanes_phase_marks
  envu+=("LOOMWRIGHT_UNATTENDED=$ph_kind")
  envu+=("LOOMWRIGHT_RUN_ID=$ph_run")
  in=/dev/null
  if [ -n "$prompt" ]; then
    in="$PH_DIR/stdin.json"
    jq -n -c --arg c "$prompt" '{type: "user", message: {role: "user", content: $c}}' > "$in" || return 1
  fi
  touch "$PH_LOG" || return 1; rm -f "$PH_DIED"
  off="$(wc -c < "$PH_LOG" | tr -d ' ')"
  printf '%s\n' "$off" > "$PH_DIR/offset" || return 1
  # >>> phase spawn (the only process start of this module)
  LOOMWRIGHT_LANE_RUN_KIND=phase nohup bash "$SELF" _lane-run "$PH_CO" "$PH_LOG" "$PH_DIED" "$in" -- \
    env "${envu[@]}" CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 \
    LOOMWRIGHT_PHASE_DIR="$PH_DIR" LOOMWRIGHT_RUN_LOCK_SESSION_ID="$csid" claude "${flags[@]}" >> "$PH_LOG" 2>&1 &
  pid=$!
  # <<< phase spawn
  st="$(ps -o lstart= -p "$pid" 2>/dev/null | _trim_ws)"
  printf '%s\t%s\n' "$pid" "$st" > "$PH_DIR/pid"
  # the launch lock is released only once a second caller's liveness check would see this process
  i=0
  while [ "$i" -lt 25 ] && kill -0 "$pid" 2>/dev/null && ! _lanes_phase_alive; do sleep 0.1; i=$((i + 1)); done
  # process registry (af/39e): fail-safe, fully redirected, never invokes claude (the phase cap is proc-registry.sh's);
  # its --expect waits past nohup's exec itself, and the _lane-run wrapper is a WRAPPER KIND (proc-registry.sh header):
  # this entry is the wrapper's, the wrapper registers the session itself (LOOMWRIGHT_LANE_RUN_KIND above)
  bash "$HERE/proc-registry.sh" register --pid "$pid" --kind phase --purpose "_lane-run wrapper of phase session $PH_PHASE of run $PH_RUN ($verb)" --runfile "$PH_AUTO/$PH_RUN.md" --run-id "$PH_RUN" --repo "$PH_CO" --expect "_lane-run $PH_CO $PH_LOG " --stop-hint "kill -TERM $pid (the _lane-run wrapper TERMs the phase's headless session)" </dev/null >/dev/null 2>&1 || true
  s="$(_lanes_await_init "$PH_LOG" "$off" "$pid")"
  [ -n "$s" ] && printf '%s\n' "$s" > "$PH_DIR/session"
  [ -n "$s" ] || s="$(_lanes_phase_sid)"
  echo "$PH_SUB: $verb $PH_PHASE (pid $pid, session ${s:-unknown}) $label — wait with phase-wait"
}

# ==================================================================================================
# phase-check — READ-ONLY; always exit 0.
lanes_phase_check() {
  [ "$#" -eq 0 ] || die "phase-check: takes no arguments"
  command -v jq >/dev/null 2>&1 || { echo "phase-check: unavailable — jq missing"; return 0; }
  command -v claude >/dev/null 2>&1 || { echo "phase-check: unavailable — no claude on PATH"; return 0; }
  _lanes_regime_ok || { echo "phase-check: unavailable — CLI advertises no pinnable permission regime (--permission-prompt-tool, --allowedTools, --disallowedTools)"; return 0; }
  echo "phase-check: ok"
}

# phase-launch <runfile> <phase> --owner-command '<cmd>' --coordinator-session <sid> -- <phase prompt>
lanes_phase_launch() {
  local rf="" ph="" owner="" csid="" prompt="" rc
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --owner-command) _lanes_need "$#" phase-launch "$1"; owner="$2"; shift 2 ;;
      --coordinator-session) _lanes_need "$#" phase-launch "$1"; csid="$2"; shift 2 ;;
      --) shift; prompt="$*"; break ;;
      *) if [ -z "$rf" ]; then rf="$1"; elif [ -z "$ph" ]; then ph="$1"; else die "phase-launch: unexpected argument '$1'"; fi; shift ;;
    esac
  done
  _lanes_phase_ctx "$rf" "$ph" phase-launch
  if [ -z "$owner" ]; then echo "phase-launch: BLOCKED — $PH_PHASE — no owner command — need the owner"; return 3; fi
  # a held run (or held lane) starts no new phase session — the one running finishes (automate-hold.sh)
  local hw
  if hw="$(bash "${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}" check-runfile "$rf" 2>/dev/null)" && [ -n "$hw" ]; then
    echo "phase-launch: HELD — $PH_PHASE — $hw — nothing started; it starts after the release"; return 4
  fi
  case "$csid" in ''|*[!A-Za-z0-9_-]*) die "phase-launch: --coordinator-session needs the coordinator's session id ([A-Za-z0-9_-]+)" ;; esac
  [ -n "$prompt" ] || die "phase-launch: no phase prompt (pass it after --)"
  mkdir -p "$PH_DIR/inbox/questions" "$PH_DIR/inbox/answers" 2>/dev/null || die "phase-launch: cannot create $PH_DIR"
  _lt_lock "$PH_DIR/launch" || { echo "phase-launch: refused — $PH_PHASE — launch lock busy (another launch of this phase is in flight)"; return 1; }
  if _lanes_phase_alive; then
    _lt_unlock "$PH_DIR/launch"
    echo "phase-launch: refused — $PH_PHASE — already running (pid $(cut -f1 "$PH_DIR/pid" 2>/dev/null))"; return 1
  fi
  if ! _lanes_regime_ok; then
    _lt_unlock "$PH_DIR/launch"
    echo "phase-launch: BLOCKED — $PH_PHASE — CLI advertises no pinnable permission regime — need the owner"; return 3
  fi
  rm -f "$PH_DIR/session"
  if ! { printf '%s\n' "$csid" > "$PH_DIR/coordinator.tmp.$$" && mv "$PH_DIR/coordinator.tmp.$$" "$PH_DIR/coordinator"; }; then
    rm -f "$PH_DIR/coordinator.tmp.$$"; _lt_unlock "$PH_DIR/launch"; die "phase-launch: cannot record the coordinator session ($PH_DIR/coordinator)"
  fi
  # the sidecar beside the run file is per run, not per item: a previous item's copy left there would read as
  # THIS launch's result, so a fresh launch clears it (a resume after phase-answer keeps what the session wrote)
  rm -f "$PH_SIDECAR"
  _lanes_phase_spawn "$prompt" "" launched "(launch)" "$csid"; rc=$?
  _lt_unlock "$PH_DIR/launch"
  return "$rc"
}

# phase-wait <runfile> <phase> [--timeout S]
lanes_phase_wait() {
  local rf="" ph="" to=540 i=0 last id qf sid
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --timeout) _lanes_need "$#" phase-wait "$1"; to="$2"; shift 2 ;;
      *) if [ -z "$rf" ]; then rf="$1"; elif [ -z "$ph" ]; then ph="$1"; else die "phase-wait: unexpected argument '$1'"; fi; shift ;;
    esac
  done
  case "$to" in ''|*[!0-9]*) die "phase-wait: --timeout needs whole seconds" ;; esac
  _lanes_phase_ctx "$rf" "$ph" phase-wait
  [ -f "$PH_DIR/pid" ] || { echo "phase-wait: died — $PH_PHASE was never launched (no $PH_DIR/pid)"; return 6; }
  while _lanes_phase_alive; do
    if [ "$i" -ge $((to * 5)) ]; then echo "phase-wait: running — session $(_lanes_phase_sid | grep . || echo unknown)"; return 3; fi
    sleep 0.2; i=$((i + 1))
  done
  if [ -e "$PH_DIED" ]; then
    echo "phase-wait: died — the session exited with no result line ($(tr '\t\n' '  ' < "$PH_DIED" | sed 's/ *$//'))"; return 6
  fi
  last="$(_lanes_phase_last_result)"
  [ -n "$last" ] || { echo "phase-wait: died — no result line since the last launch"; return 6; }
  sid="$(jq -r '.session_id // empty' <<<"$last" 2>/dev/null)"; [ -n "$sid" ] || sid="$(_lanes_phase_sid)"
  if [ "$(jq -r '.stop_reason // empty' <<<"$last" 2>/dev/null)" = "tool_deferred" ]; then
    id="$(jq -r '.deferred_tool_use.id // empty' <<<"$last" 2>/dev/null)"
    case "$id" in ''|*[!A-Za-z0-9_-]*) echo "phase-wait: died — deferred on an unreadable tool_use id"; return 6 ;; esac
    qf="$PH_DIR/inbox/questions/$id.json"
    [ -s "$qf" ] || { echo "phase-wait: died — deferred on $id with no recorded question (the relay hook did not record it)"; return 6; }
    [ -e "$PH_DIR/inbox/answers/$id.json" ] && { echo "phase-wait: died — $id answered but the session was not resumed"; return 6; }
    echo "phase-wait: question — $id $qf"; return 5
  fi
  # no sidecar ⇒ died (never `done`: the file a done line names must be THIS session's). The driver's died-report
  # path keeps the downstream fallbacks — a saved brief or an opened PR is still found there
  [ -s "$PH_SIDECAR" ] || { echo "phase-wait: died — the session ended without writing its result sidecar ($PH_SIDECAR)"; return 6; }
  echo "phase-wait: done — session ${sid:-unknown} result $PH_SIDECAR"
}

# phase-answer <runfile> <phase> <tool_use_id> --owner-command '<cmd>' [--answered-by <who>] [--answer <label> [--note-file <path>] | --answers-file <path>]
# (neither flag: stdin answers JSON; read once by relay.sh _lanes_answer_input, so a host that refuses pipes can answer)
lanes_phase_answer() {
  local rf="" ph="" id="" owner="" qf af last in out sid csid note rc alabel="" ahave=0 afile="" nfile="" by=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --owner-command) _lanes_need "$#" phase-answer "$1"; owner="$2"; shift 2 ;;
      --answered-by) _lanes_need "$#" phase-answer "$1"; [ -n "$2" ] || die "phase-answer: refused — --answered-by needs a name"; by="$2"; shift 2 ;;
      --answer) _lanes_need "$#" phase-answer "$1"; alabel="$2"; ahave=1; shift 2 ;;
      --answers-file) _lanes_need "$#" phase-answer "$1"; [ -n "$2" ] || die "phase-answer: refused — --answers-file needs a path"; afile="$2"; shift 2 ;;
      --note-file) _lanes_need "$#" phase-answer "$1"; [ -n "$2" ] || die "phase-answer: refused — --note-file needs a path"; nfile="$2"; shift 2 ;;
      *) if [ -z "$rf" ]; then rf="$1"; elif [ -z "$ph" ]; then ph="$1"; elif [ -z "$id" ]; then id="$1"; else die "phase-answer: unexpected argument '$1'"; fi; shift ;;
    esac
  done
  _lanes_phase_ctx "$rf" "$ph" phase-answer
  _lanes_by_check "$by" phase-answer
  case "$id" in ''|*[!A-Za-z0-9_-]*) die "phase-answer: bad tool_use_id '$id'" ;; esac
  qf="$PH_DIR/inbox/questions/$id.json"; af="$PH_DIR/inbox/answers/$id.json"
  [ -s "$qf" ] || die "phase-answer: refused — no recorded question $id"
  [ -e "$af" ] && die "phase-answer: refused — $id already answered"
  _lanes_phase_alive && die "phase-answer: refused — $PH_PHASE is still running"
  last="$(_lanes_phase_last_result)"
  [ "$(jq -r '.stop_reason // empty' <<<"$last" 2>/dev/null)" = "tool_deferred" ] || die "phase-answer: refused — $PH_PHASE did not park on a question"
  [ "$(jq -r '.deferred_tool_use.id // empty' <<<"$last" 2>/dev/null)" = "$id" ] || die "phase-answer: refused — $PH_PHASE is parked on another question"
  _lanes_answer_input "$alabel" "$ahave" "$afile" "$nfile" phase-answer; in="$LN_ANSWER_IN"
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$in" || die "phase-answer: refused — answers are not a JSON object"
  out="$(_lanes_validate_answers "$qf" "$in")" || die "phase-answer: refused — $(sed -E 's/^jq: error \(at [^)]*\): //' <<<"$out")"
  sid="$(jq -r '.session_id // empty' <<<"$last")"; [ -n "$sid" ] || sid="$(_lanes_phase_sid)"
  [ -n "$sid" ] || die "phase-answer: refused — no session id to resume"
  csid="$(sed -n 1p "$PH_DIR/coordinator" 2>/dev/null)"
  case "$csid" in ''|*[!A-Za-z0-9_-]*) die "phase-answer: refused — no recorded coordinator session ($PH_DIR/coordinator)" ;; esac
  note="$(jq -r '.note // ""' <<<"$in")"
  if [ -z "$owner" ]; then echo "phase-answer: BLOCKED — $PH_PHASE — no owner command — need the owner"; return 3; fi
  # authority + regime BEFORE the answer is written, under the launch lock, so an overlapping answer sees it.
  _lt_lock "$PH_DIR/launch" || die "phase-answer: refused — $PH_PHASE — launch lock busy (another launch of this phase is in flight)"
  if [ -e "$af" ]; then _lt_unlock "$PH_DIR/launch"; die "phase-answer: refused — $id already answered"; fi
  if _lanes_phase_alive; then _lt_unlock "$PH_DIR/launch"; die "phase-answer: refused — $PH_PHASE is still running"; fi
  if ! _lanes_regime_ok; then
    _lt_unlock "$PH_DIR/launch"
    echo "phase-answer: BLOCKED — $PH_PHASE — CLI advertises no pinnable permission regime — need the owner"; return 3
  fi
  _lanes_answer_file_write "$af" "$out" "$note" "phase-answer" "" "" "$by" \
    || { _lt_unlock "$PH_DIR/launch"; die "phase-answer: cannot write the answer file"; }
  [ -n "$note" ] && echo "phase-answer: note recorded and delivered to the session as an annotation (never the decision)"
  _lanes_phase_spawn "" "$sid" resumed "(after answer $id)" "$csid"; rc=$?
  _lt_unlock "$PH_DIR/launch"
  return "$rc"
}
