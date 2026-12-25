now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
_trim_ws() { tr -s ' ' | sed 's/^ //; s/ $//'; }
_clean() { local v="${1:-}"; [ -n "$v" ] || v="-"; printf '%s' "$v" | tr '\t\n' '  '; }

# _lanes_need <argc> <subcmd> <flag> — a value-taking flag given last dies instead of `shift 2` looping.
_lanes_need() { [ "$1" -ge 2 ] || die "$2: $3 needs a value"; }

# ---- lane table (D6) ----------------------------------------------------------------------------
# Locks are `<file>.lock` dirs held by creating their `holder` file with O_EXCL. The `mkdir` command is
# not the test, because uutils `mkdir` exits 0 on an existing directory. The file names the holder: this script's pid and its `ps -o lstart=` (read in the C locale, so a waiter
# with another LC_TIME never misreads a live holder as recycled). A lock is reclaimed ONLY when that
# holder is dead (pid gone, or a recycled pid with another start time), or when it has carried no
# holder line for ~5 s (its creator died between the create and the write, which takes
# milliseconds; a directory with no holder file at all has no holder and is simply taken). A live holder is waited on, bounded by LOOMWRIGHT_LANES_LOCK_WAIT_S (default 30):
# past it _lt_lock returns 1 and the caller fails rather than steal the lock. A reclaim happens under
# a second `<file>.lock.reclaim` O_EXCL file and re-reads the holder there, so two waiters never both remove
# the same stale lock (the second one would otherwise remove the first one's fresh lock). _lt_unlock
# removes a lock only when this process holds it. One process never takes the same lock twice.
_LT_ME=""
_lt_me() { # this process's holder line: "<pid> <lstart>"
  [ -n "$_LT_ME" ] || _LT_ME="$$ $(env LC_ALL=C ps -o lstart= -p "$$" 2>/dev/null | _trim_ws)"
  printf '%s' "$_LT_ME"
}
_lt_holder() { sed -n 1p "$1/holder" 2>/dev/null; }
_lt_holder_dead() { # <holder line> — 0 only for a holder that is VERIFIED gone
  local p="${1%% *}" s="" cur
  case "$1" in *" "*) s="${1#* }" ;; esac
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  command -v ps >/dev/null 2>&1 || return 1   # cannot verify ⇒ never steal
  cur="$(env LC_ALL=C ps -o lstart= -p "$p" 2>/dev/null | _trim_ws)"
  [ -z "$cur" ] && return 0
  [ -n "$s" ] && [ "$cur" != "$s" ] && return 0
  return 1
}
_lt_reclaim() { # <lockdir> <holder line seen ('' = holder-less)> — remove it iff still that stale state
  local d="$1" g="$1.reclaim" i=0
  while ! ( set -C; : > "$g" ) 2>/dev/null; do
    i=$((i + 1)); [ "$i" -gt 50 ] && { rm -rf "$g" 2>/dev/null; i=0; }   # a reclaim takes milliseconds
    sleep 0.1
  done
  if [ -d "$d" ] && [ "$(_lt_holder "$d")" = "$2" ]; then rm -rf "$d"; fi
  rm -f "$g" 2>/dev/null
  return 0
}
# _lt_take <lockdir> — 0 when THIS call created the holder file. The -e test only spares a waiter the
# `ps` in _lt_me on every retry; the O_EXCL create is what decides.
_lt_take() {
  [ ! -e "$1/holder" ] || return 1
  mkdir "$1" 2>/dev/null || :   # mkdir-ok: its exit status is ignored, the O_EXCL stamp below decides who holds the lock
  ( set -C; printf '%s\n' "$(_lt_me)" > "$1/holder" ) 2>/dev/null
}
_lt_lock() {
  local d="$1.lock" w="${LOOMWRIGHT_LANES_LOCK_WAIT_S:-30}" i=0 orphan=0 h
  case "$w" in ''|*[!0-9]*) w=30 ;; esac
  while ! _lt_take "$d"; do
    h="$(_lt_holder "$d")"
    if [ -n "$h" ]; then
      orphan=0
      if _lt_holder_dead "$h"; then _lt_reclaim "$d" "$h"; continue; fi
    elif [ -d "$d" ]; then
      orphan=$((orphan + 1))
      if [ "$orphan" -ge 50 ]; then _lt_reclaim "$d" ""; orphan=0; continue; fi
    fi
    i=$((i + 1)); [ "$i" -ge $((w * 10)) ] && return 1
    sleep 0.1
  done
  return 0
}
_lt_unlock() {
  local d="$1.lock"
  [ "$(_lt_holder "$d")" = "$(_lt_me)" ] || return 0
  rm -f "$d/holder"; rmdir "$d" 2>/dev/null
  return 0
}

# _lt_set <table> <lane> <col> <val> [<col> <val> ...] — rewrite one row's columns (1-based).
_lt_set() {
  local f="$1" lane="$2" spec="" rc; shift 2
  [ -f "$f" ] || return 1
  _lt_lock "$f" || { echo "automate-lanes: lane table lock busy (live holder): $f.lock" >&2; return 1; }
  (
    while [ "$#" -ge 2 ]; do export "LT_C$1=$(_clean "$2")"; spec="$spec $1"; shift 2; done
    LT_SPEC="$spec" LT_LANE="$lane" awk -F'\t' -v OFS='\t' '
      BEGIN { n = split(ENVIRON["LT_SPEC"], s, " ") }
      $1 == ENVIRON["LT_LANE"] { for (i = 1; i <= n; i++) $(s[i]) = ENVIRON["LT_C" s[i]] }
      { print }' "$f" > "$f.tmp.$$" && mv "$f.tmp.$$" "$f"
  )
  rc=$?; _lt_unlock "$f"; return "$rc"
}

# _lt_get <table> <lane> <col> — one column ('' for `-` or no row).
_lt_get() {
  [ -f "$1" ] || return 0
  awk -F'\t' -v l="$2" -v c="$3" '$1 == l { v = $c } END { if (v != "-") printf "%s", v }' "$1"
}

# ---- lane context -------------------------------------------------------------------------------
# _lane_ctx <lane_dir> — sets LN_* from <lane_dir>/.supervisor/lane.json; returns 1 when not a lane.
_lane_ctx() {
  local d="${1:-}" j
  [ -n "$d" ] && [ -d "$d" ] || return 1
  LN_DIR="$(cd "$d" && pwd -P)"; j="$LN_DIR/.supervisor/lane.json"
  [ -s "$j" ] || return 1
  LN_LANE="$(jq -r '.lane // empty' "$j" 2>/dev/null)"
  LN_RUN="$(jq -r '.run_id // empty' "$j" 2>/dev/null)"
  LN_PARENT="$(jq -r '.parent_run_id // empty' "$j" 2>/dev/null)"
  LN_PRIMARY="$(jq -r '.primary // empty' "$j" 2>/dev/null)"
  case "$LN_LANE" in L[0-9]|L[0-9][0-9]) ;; *) return 1 ;; esac
  case "$LN_PARENT" in ''|*/*|.*) return 1 ;; esac
  [ "$LN_RUN" = "$LN_PARENT-$LN_LANE" ] || return 1
  [ -n "$LN_PRIMARY" ] || return 1
  LN_TABLE="$LN_PRIMARY/.supervisor/automate/$LN_PARENT.lanes"
  LN_ROOT="$(dirname "$LN_DIR")"
  LN_LOG="$LN_ROOT/$LN_LANE.stream.log"
  LN_DIED="$LN_ROOT/$LN_LANE.died"
  LN_INBOX="$LN_DIR/.supervisor/inbox"
  return 0
}

# ---- per-lane host state dir (host mode) ----------------------------------------------------------
# Under host mode (LOOMWRIGHT_HOST_MODE=1, host-mode.sh) the coordinator's LOOMWRIGHT_HOST_STATE_DIR holds ITS
# gate state: state.md, guard/, logs/. A lane inheriting it shared ONE state.md and guard/ with every other lane,
# so the finalize-publish guard read whichever lane wrote last and denied every other lane's push
# (automate_run_unrun; run automate-2026-12-09-005520). Each lane therefore gets its own dir.
# FIXED FOR THE LANE'S LIFE: a host may give every coordinator session its own LOOMWRIGHT_HOST_STATE_DIR (Loomwright
# Studio: one per coordinator turn), so a dir derived from the CURRENT one is new and empty on every relaunch, and a
# `--continue` Supervisor then reads no state.md and FINALIZE's push is denied. The dir is chosen once, at the lane's
# first launch, and recorded coordinator-side in <primary>/.supervisor/automate/<parent>.<lane>.host-state (one
# line, the absolute path; _lanes_host_state_rec). Every later launch — --resume-run, --continue, an answer resume,
# a phase session — from any coordinator session reuses it after re-checking it (_lanes_host_state_check): never
# re-created, never replaced, never the shared dir; a recorded dir that fails the check refuses the launch.
# _lanes_host_state <checkout> [<create 1|0>] — prints the lane's own host state dir and returns 0. Prints nothing,
# rc 0, when it does not apply: host mode off, <checkout> not a lane, or no record and no LOOMWRIGHT_HOST_STATE_DIR
# (the D1 fallback already keys on the lane clone). With a record, the recorded dir (rc 1 and the reason when it
# fails its check). With none, create=1 (the launchers) picks the dir under the current parent's — the parent (for an
# already-named dir, its dirname) must pass lw_host_state_dir for the primary and the lane clone BEFORE anything is
# created — and records it:
#   - the current dir when it is already named `lane-<lane run id>` (a session the lane itself started), else
#   - LANES LAUNCHED BEFORE THE RECORD EXISTED: the newest (by its state.md's mtime) of the lane's own earlier dirs —
#     `lane-<lane run id>` directly under the parent or under any directory beside the parent — that passes
#     _lanes_host_state_check and holds a regular state.md; a candidate failing either is skipped, never used. This
#     reads only the layout `<anything>/<per-session dir>/lane-<lane run id>`, never a host's names. Else
#   - `<parent>/lane-<lane run id>`, created by _lw_private_mkdir.
# Any failure prints the reason and returns 1 — the caller refuses the launch, never falls back to the shared dir.
# create=0 (readers): nothing is created or recorded; with no record, rc 2 when the dir is absent or not private.
# Runs in a subshell (sets no LN_*).
_lanes_host_state() (
  local co="$1" create="${2:-1}" cur name d p rec made=0
  [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ] || exit 0
  [ -e "$co/.supervisor/lane.json" ] || exit 0
  _lane_ctx "$co" || { printf 'not a valid lane: %s' "$co"; exit 1; }
  . "$HERE/host-mode.sh" 2>/dev/null && command -v _lw_private_mkdir >/dev/null 2>&1 \
    || { printf 'host-mode.sh unreadable beside %s' "$SELF"; exit 1; }
  rec="$(_lanes_host_state_rec)"
  { [ -e "$rec" ] || [ -L "$rec" ]; } && { d="$(_lanes_host_state_recorded "$rec")" || { printf '%s' "$d"; exit 1; }; printf '%s' "$d"; exit 0; }
  [ -n "${LOOMWRIGHT_HOST_STATE_DIR:-}" ] || exit 0
  cur="$LOOMWRIGHT_HOST_STATE_DIR"; name="lane-$LN_RUN"
  while [ "${#cur}" -gt 1 ] && [ "${cur%/}" != "$cur" ]; do cur="${cur%/}"; done
  # the parent is validated BEFORE anything is created, on both paths: an already-named dir's parent is its dirname
  if [ "${cur##*/}" = "$name" ]; then p="${cur%/*}"; [ -n "$p" ] || p=/; else p="$cur"; fi
  { LOOMWRIGHT_HOST_STATE_DIR="$p" lw_host_state_dir "$LN_PRIMARY" >/dev/null && LOOMWRIGHT_HOST_STATE_DIR="$p" lw_host_state_dir "$LN_DIR" >/dev/null; } \
    || { printf 'LOOMWRIGHT_HOST_STATE_DIR unusable (%s): not an absolute existing directory outside the primary and lane checkouts' "$cur"; exit 1; }
  d="$p/$name"; [ "$p" = / ] && d="/$name"
  if [ "$create" = 1 ]; then
    if [ "${cur##*/}" != "$name" ]; then
      local a; a="$(_lanes_host_state_adopt "$p" "$name")"; [ -n "$a" ] && d="$a"
    fi
    [ -e "$d" ] || [ -L "$d" ] || made=1
    _lw_private_mkdir "$d" || { printf 'cannot create a private lane host state dir %s' "$d"; exit 1; }
  else
    _lw_private_dir "$d" || exit 2
  fi
  # backstop only: d is a direct child of the validated parent (or a checked adoption), so this cannot fire once
  # that check passed. Any new refusal belongs ABOVE the create step (_lw_private_mkdir), never here, or a refused
  # launch leaves a dir behind.
  LOOMWRIGHT_HOST_STATE_DIR="$d" lw_host_state_dir "$LN_DIR" >/dev/null || { printf 'lane host state dir %s is inside the lane checkout' "$d"; exit 1; }
  if [ "$create" = 1 ]; then
    # first writer wins (O_EXCL): a launcher that lost the race (two launchers of one lane with separate locks, e.g.
    # a --continue overlapping a phase-launch) uses the record the winner wrote, and removes the dir it created
    # itself for nothing — only when it made it and it is still empty (rmdir), never a dir that was already there
    if ! ( set -C; printf '%s\n' "$d" > "$rec" ) 2>/dev/null; then
      { [ -e "$rec" ] || [ -L "$rec" ]; } || { printf 'cannot record the lane host state dir in %s' "$rec"; exit 1; }
      local mine="$d"
      d="$(_lanes_host_state_recorded "$rec")" || { printf '%s' "$d"; exit 1; }
      [ "$made" = 1 ] && [ "$mine" != "$d" ] && rmdir "$mine" 2>/dev/null
    fi
  fi
  printf '%s' "$d"
)
# _lanes_host_state_rec — the coordinator-side record of the lane's host state dir (needs _lane_ctx's LN_*).
_lanes_host_state_rec() { printf '%s' "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.$LN_LANE.host-state"; }
# _lanes_host_state_check <dir> — 0 when <dir> may be this lane's host state dir: an absolute path named
# `lane-<lane run id>`, private (_lw_private_dir: a real dir, not a symlink, owned by this user, not group- or
# world-writable), outside the primary and the lane checkout (lw_host_state_dir). Else prints why, returns 1.
# Needs _lane_ctx's LN_* and host-mode.sh.
_lanes_host_state_check() {
  local d="$1"
  case "$d" in /*) ;; *) printf 'not an absolute path: %s' "$d"; return 1 ;; esac
  [ "${d##*/}" = "lane-$LN_RUN" ] || { printf 'not named lane-%s: %s' "$LN_RUN" "$d"; return 1; }
  _lw_private_dir "$d" || { printf 'not a private directory (missing, a symlink, not owned by this user, or group/world-writable): %s' "$d"; return 1; }
  { LOOMWRIGHT_HOST_STATE_DIR="$d" lw_host_state_dir "$LN_PRIMARY" >/dev/null && LOOMWRIGHT_HOST_STATE_DIR="$d" lw_host_state_dir "$LN_DIR" >/dev/null; } \
    || { printf 'inside the primary or the lane checkout: %s' "$d"; return 1; }
  return 0
}
# _lanes_host_state_recorded <record> — the recorded dir, re-checked on every read: the record must be a regular
# file (not a symlink) holding exactly one line, and that line must pass _lanes_host_state_check. Else prints the
# reason and returns 1 — the caller refuses; nothing is re-created and no other dir is chosen.
_lanes_host_state_recorded() {
  local f="$1" d n why
  { [ -f "$f" ] && [ ! -L "$f" ]; } || { printf 'lane host state record %s is not a regular file' "$f"; return 1; }
  n="$(awk 'END { print NR }' "$f" 2>/dev/null)"; d="$(head -1 "$f" 2>/dev/null)"
  { [ "$n" = 1 ] && [ -n "$d" ]; } || { printf 'lane host state record %s does not hold exactly one path' "$f"; return 1; }
  why="$(_lanes_host_state_check "$d")" || { printf 'recorded lane host state dir refused — %s (record %s)' "$why" "$f"; return 1; }
  printf '%s' "$d"
}
# _lanes_host_state_adopt <parent> <name> — a lane launched before the record existed: the newest of its earlier
# dirs, `<parent>/<name>` and `<parent>/../*/<name>`, that passes _lanes_host_state_check and holds a regular
# state.md (newest by that state.md's mtime). Prints nothing when none qualifies.
_lanes_host_state_adopt() {
  local p="$1" name="$2" gp c best=""
  gp="${p%/*}"; [ -n "$gp" ] || gp=/
  for c in "$p/$name" "$gp"/*/"$name"; do
    [ -d "$c" ] && [ ! -L "$c" ] || continue
    [ -f "$c/state.md" ] && [ ! -L "$c/state.md" ] || continue
    _lanes_host_state_check "$c" >/dev/null || continue
    if [ -z "$best" ] || [ "$c/state.md" -nt "$best/state.md" ]; then best="$c"; fi
  done
  printf '%s' "$best"
}
# _lanes_host_state_seed <checkout> <host state dir|''> — the launchers, right before a lane or phase session starts:
# make the dir's state.md current for the session the lane clone's state.md names, through the projector
# (`build-state.sh --seed`: the session's log when the dir has one, else the live repo seed plus the lane's live
# branch; it writes nothing for a missing, terminal or other-session seed). A `--continue` Supervisor skips INIT, so
# without this a dir with no state.md left FINALIZE's guard reading a repo seed with no branch (denied). Advisory:
# always returns 0 — a dir it could not seed still meets the guard, which fails closed. The session it seeds is the
# PLUGIN session state.md names (the one the guard and build-state key on), deliberately not the Claude session
# `--resume` reuses (_lanes_session_id, the lane table): the two are independent ids and nothing here needs them to
# agree — a lane whose state.md names no session, or a terminal or other one, is simply not seeded.
_lanes_host_state_seed() {
  local co hs="${2:-}" sid
  [ -n "$hs" ] || return 0
  co="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
  sid="$(sed -nE 's/^- session_id:[[:space:]]*//p' "$co/.supervisor/state.md" 2>/dev/null | head -1 | tr -cd 'A-Za-z0-9_-')"
  [ -n "$sid" ] || return 0
  LOOMWRIGHT_HOST_MODE=1 LOOMWRIGHT_HOST_STATE_DIR="$hs" bash "$HERE/build-state.sh" --seed "$sid" "$co" </dev/null >/dev/null 2>&1 || :
  return 0
}
# _lanes_state_sup <lane_dir> — the dir lane-status reads the lane's Supervisor state.md and session logs from: the
# lane's host state dir when it exists and host-mode.sh's lw_state_md_read picks its state.md, else <lane_dir>/.supervisor.
_lanes_state_sup() (
  local d
  if d="$(_lanes_host_state "$1" 0)" && [ -n "$d" ] && . "$HERE/host-mode.sh" 2>/dev/null \
    && [ "$(LOOMWRIGHT_HOST_STATE_DIR="$d" lw_state_md_read "$1" 2>/dev/null)" = "$d/state.md" ]; then
    printf '%s' "$d"
  else printf '%s/.supervisor' "$1"; fi
)

# ---- shared liveness helper (lane-remove, pick-guard; Subtask 2's lane-status reuses it) ------------
# lanes_proc_alive <pid> <pid_start> <lane_dir> — 0 only for a VERIFIED live lane process.
lanes_proc_alive() {
  local pid="${1:-}" st="${2:-}" dir="${3:-}" cur
  case "$pid" in ''|-|*[!0-9]*) return 1 ;; esac
  command -v ps >/dev/null 2>&1 || return 0   # cannot verify ⇒ treat as alive (callers are gates)
  cur="$(ps -o lstart= -p "$pid" 2>/dev/null | _trim_ws)"
  [ -n "$cur" ] || return 1
  [ "$cur" = "$(printf '%s' "$st" | _trim_ws)" ] || return 1
  _lanes_proc_cmd "$pid" "$dir"
}
# _lanes_proc_cmd <pid> <lane_dir> — 0 when that process runs the lane's wrapper command line.
_lanes_proc_cmd() {
  case "$(ps -ww -o command= -p "$1" 2>/dev/null)" in
    *"automate-lanes.sh _lane-run $2 "*|*"automate-lanes.sh _lane-run $2") return 0 ;;
  esac
  return 1
}
# _lanes_proc_unproven <pid> <pid_start> <lane_dir> — 0 when the recorded pid runs this lane's wrapper but its start time
# reads differently (`ps` prints it in the caller's language and time zone). Not proven, so never signalled; a caller that
# deletes the clone refuses on it.
_lanes_proc_unproven() {
  case "${1:-}" in ''|-|*[!0-9]*) return 1 ;; esac
  ! lanes_proc_alive "$1" "$2" "$3" && _lanes_proc_cmd "$1" "$3"
}

# _lanes_trip_live <trip file> — 0 when the memory-guard trip file (lane-sampler.sh) holds new launches:
# it exists AND either carries no `sampler_pid:` line (hand-written, or written before the line existed)
# or names a pid that `kill -0` finds alive; a malformed pid holds too (fail-closed). 1 otherwise — a
# sampler that was reaped or stopped holds no lane. The ONE reader of the trip file: lane-launch's
# admission (_lanes_admission) and lane-status's `memory_pressure` both call it, so the two never disagree.
# A bare `kill -0`, not lanes_proc_alive: the trip file records no start time, so a reused pid reads
# alive and holds (the safe side) until a sampler clears the file.
_lanes_trip_live() {
  local f="${1:-}" pid
  [ -e "$f" ] || return 1
  pid="$(awk '/^sampler_pid:/ { sub(/^sampler_pid:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }' "$f" 2>/dev/null)"
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  kill -0 "$pid" 2>/dev/null && return 0
  return 1
}

# _lanes_clip <n> — stdin (one line) clipped to at most <n> characters on a whitespace boundary and
# marked ` …`; a line that fits is unchanged, and a line with no whitespace to cut at is kept whole.
# Never `cut -c` alone: a cut inside a PR URL leaves a partial `owner/repo` slug, which meta-sync's
# forge_slug scrub refuses (fail closed) — wave W2's L2 metadata push stopped on exactly that.
_lanes_clip() {
  local s c
  s="$(cat)"; c="$(printf '%s' "$s" | cut -c1-"$1")"
  [ "$c" = "$s" ] && { printf '%s' "$s"; return 0; }
  case "$c" in
    *[[:space:]]*) printf '%s …' "$(printf '%s' "$c" | sed -E 's/[[:space:]]+[^[:space:]]*$//')" ;;
    *) printf '%s' "$s" ;;
  esac
}

# _lanes_resume_in_flight <stream_log> <inbox> <now_epoch> [any] — the answer-relaunch gap (wave 7, run
# automate-2026-10-15-163325: lane-wait reported L21 / L23 / L24 `stalled` seconds before each read running).
# lane-answer writes the answer file FIRST — so the question stops being pending — and only then spawns
# the resume, whose process lanes_proc_alive cannot see until its wrapper has exec'd (and `claude --help`
# probes the regime in between): in that window a lane with no live process, no pending question and no
# park read `stalled`, inviting the one allowed `--continue` to be spent on a lane already resuming.
# 0 (prints `<id> (written <at>)`) when the lane's last result line is still the `tool_deferred` exit on
# question <id>, answers/<id>.json exists — so no resumed session has written a result since — and that
# answer was written within LOOMWRIGHT_LANES_RESUME_GRACE_S (default 120) of <now>. With `any`, the age
# bound is dropped (the stalled reason names the answer). An unreadable time ⇒ 1: the lane reads stalled,
# never a hidden stall. A resume that died leaves the .died marker, classified before this. Callers:
# _lanes_lane_json (status-read.sh) and _lanes_quick_state (status.sh); _lanes_epoch is status-read.sh's.
_lanes_resume_in_flight() {
  local last id af at e g="${LOOMWRIGHT_LANES_RESUME_GRACE_S:-120}"
  case "$g" in ''|*[!0-9]*) g=120 ;; esac
  # the log's TAIL only (cheap enough for the Stop hook's _lanes_quick_state): with no live process and no
  # .died marker nothing has run since the deferred exit, so its result line is among the last lines
  last="$(tail -n 50 "$1" 2>/dev/null | grep '^{' | jq -c -R 'fromjson? | select(.type == "result")' 2>/dev/null | tail -1)"
  [ "$(jq -r '.stop_reason // empty' <<<"$last" 2>/dev/null)" = tool_deferred ] || return 1
  id="$(jq -r '.deferred_tool_use.id // empty' <<<"$last" 2>/dev/null)"
  case "$id" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  af="$2/answers/$id.json"; [ -f "$af" ] || return 1
  at="$(jq -r '.at // empty' "$af" 2>/dev/null)"
  if [ "${4:-}" != any ]; then
    e="$(_lanes_epoch "$at")" || return 1
    [ "$(($3 - e))" -le "$g" ] || return 1
  fi
  printf '%s (written %s)' "$id" "${at:-?}"
}

# _lanes_pending_questions <inbox> — THE pending-question reader: every recorded question id with no
# answer file, one per line. Every reader goes through it (_lanes_pending_question, lane-status's
# questions array — so lane-wait and the /lanes pane — `--inbox`, the lane-wait Stop hook). A question
# the lane abandoned and re-asked was moved to questions/superseded/ (_lanes_supersede_older), which
# the `questions/*.json` glob never matches.
_lanes_pending_questions() {
  local q id
  for q in "$1"/questions/*.json; do
    [ -f "$q" ] || continue
    id="$(basename "$q" .json)"
    [ -e "$1/answers/$id.json" ] || printf '%s\n' "$id"
  done
}

# _lanes_pending_question <inbox> — prints the first pending question id; returns 1 when there is none.
_lanes_pending_question() {
  local id; id="$(_lanes_pending_questions "$1" | head -1)"
  [ -n "$id" ] || return 1
  printf '%s' "$id"
}

# _lanes_supersede_older <lane_root> <new_id> — THE supersede rule, applied by relay-hook when it records
# a question: a lane runs ONE session and a deferred question ends its process, so a NEW question
# (another tool_use_id) from the lane means every older unanswered one was abandoned — the session
# ended a plain turn and re-asked (L8, 2026-10-16), or a bundled call was denied and re-asked. Each
# moves to questions/superseded/<id>.json (the record is kept, never deleted) with `superseded_by` and
# `superseded_at` added, and ONE lane `## Progress` line names them. A resume re-fires the SAME id after
# its answer, so a question never supersedes itself. Fail-SAFE: a failed move leaves the question
# pending, a failed annotation or Progress append is skipped, and nothing here blocks the hook's reply.
_lanes_supersede_older() {
  local root="$1" new="$2" inbox="$1/.supervisor/inbox" sd old ids="" run
  sd="$inbox/questions/superseded"
  while IFS= read -r old; do
    [ -n "$old" ] && [ "$old" != "$new" ] || continue
    mkdir -p "$sd" 2>/dev/null && mv -f "$inbox/questions/$old.json" "$sd/$old.json" 2>/dev/null || continue
    jq -c --arg by "$new" --arg at "$(now_utc)" '. + {superseded_by: $by, superseded_at: $at}' "$sd/$old.json" \
      > "$sd/$old.json.tmp.$$" 2>/dev/null && mv "$sd/$old.json.tmp.$$" "$sd/$old.json" || rm -f "$sd/$old.json.tmp.$$"
    ids="$ids${ids:+, }$old"
  done <<EOF
$(_lanes_pending_questions "$inbox")
EOF
  [ -n "$ids" ] || return 0
  run="$(jq -r '.run_id // empty' "$root/.supervisor/lane.json" 2>/dev/null)"
  case "$run" in ''|*/*|.*) return 0 ;; esac
  bash "$HELPERS" progress-append "$root/.supervisor/automate/$run.md" \
    "$(now_utc) question superseded: $ids by $new (the lane re-asked; record kept in .supervisor/inbox/questions/superseded/)" >/dev/null 2>&1 || true
  return 0
}

# _lanes_superseded_by <inbox> <id> — 0 when <id> was superseded (no live question file, a record under
# questions/superseded/); prints the newer id, or nothing when the record names none (a hand move).
_lanes_superseded_by() {
  [ -f "$1/questions/superseded/$2.json" ] && [ ! -f "$1/questions/$2.json" ] || return 1
  jq -r '.superseded_by // empty' "$1/questions/superseded/$2.json" 2>/dev/null
  return 0
}

# _lanes_superseded_msg <inbox> <id> — the refusal text for a superseded id, or returns 1.
_lanes_superseded_msg() {
  local by; by="$(_lanes_superseded_by "$1" "$2")" || return 1
  if [ -n "$by" ]; then printf '%s superseded by %s (the lane re-asked; answer %s)' "$2" "$by" "$by"
  else printf '%s superseded by a newer question (its record names none)' "$2"; fi
}

# ---- meta-sync (always with --branch) -----------------------------------------------------------
# _lanes_meta_branch <root> — prints the branch for `on <Y>`, prints nothing for `off`, returns 1 otherwise.
_lanes_meta_branch() {
  local m; m="$(bash "$SETUP_MEMORY" --root "$1" mode 2>/dev/null | head -1)"
  case "$m" in
    "on "?*) printf '%s' "${m#on }" ;;
    off) ;;
    *) return 1 ;;
  esac
}

# ---- salvage (copy, never move) -----------------------------------------------------------------
_lanes_salvage() { # <dir> <dest_parent> <label> — prints the destination
  local dir="$1" dest="$2/$3-$(date -u +%Y%m%dT%H%M%SZ)-$$" f
  mkdir -p "$dest" || return 1
  if [ -d "$dir/.git" ]; then
    git -C "$dir" rev-parse HEAD > "$dest/BASE_SHA" 2>/dev/null
    git -C "$dir" status --porcelain > "$dest/status.txt" 2>/dev/null
    git -C "$dir" diff HEAD > "$dest/tracked.patch" 2>/dev/null
    git -C "$dir" ls-files --others --exclude-standard 2>/dev/null | while IFS= read -r f; do
      [ -n "$f" ] || continue; mkdir -p "$dest/untracked/$(dirname "$f")"; cp -p "$dir/$f" "$dest/untracked/$f" 2>/dev/null
    done
  fi
  [ -d "$dir/.supervisor" ] && cp -R "$dir/.supervisor" "$dest/supervisor" 2>/dev/null
  printf '%s' "$dest"
}

# ---- relay hook settings merge (never replaces an existing `hooks` key) -------------------------
_lanes_merge_hooks() { # <settings_file> <hook_command>
  local f="$1" cmd="$2" base="{}" out
  mkdir -p "$(dirname "$f")" || return 1
  if [ -s "$f" ]; then base="$(cat "$f")"; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$base" || return 1; fi
  out="$(jq --arg h "$cmd" '
    def add($ev): .hooks[$ev] = (((.hooks[$ev]) // [])
      | if any(.[]?; (.hooks // []) | any(.[]?; .command == $h)) then .
        else . + [{matcher: "AskUserQuestion", hooks: [{type: "command", command: $h}]}] end);
    .hooks = (.hooks // {}) | add("PreToolUse") | add("PermissionRequest")' <<<"$base")" || return 1
  printf '%s\n' "$out" > "$f.tmp.$$" && mv "$f.tmp.$$" "$f"
}

# _lanes_driver_stopped <lane_dir> <run_id> — exit 0 when the lane driver's pending instruction is a terminal
# {"do":"done","status":"stopped"}. A no-result driver call re-prints the pending instruction and writes nothing, and
# that call is all a `--continue`d session has, so here it can only read the same stop again; `--resume-run` is what
# reaches RECONCILE and re-picks. The driver keeps that re-print: a bare call cannot tell a continued session from a
# retry, and a re-pick there would start Launch Pads with no owner command behind them. An absent or unreadable
# sidecar reads not stopped: the stall stays a `--continue`, whose worst case is one no-op.
_lanes_driver_stopped() {
  jq -e '(.pending_text // "") | fromjson? | select(.do == "done" and .status == "stopped")' \
    "$1/.supervisor/automate/$2.next-step.json" >/dev/null 2>&1
}
# _lanes_stopped_reason <runfile> <run_id> <pr or empty> — what to do about such a lane: its cause, and --resume-run
# (a checkpoint's re-pick resumes its Supervisor run, ns_checkpoint_task), or the owner when a resume already failed
# the same way or the phase left a PR open: a re-pick is a new Launch Pad, far dearer than the no-op it replaces.
_lanes_stopped_reason() {
  local tok="" n=1 own=0
  if [ -n "$3" ]; then tok="PR $3 open"
  else
    read -r tok n own <<<"$(awk '/^## / { sec = $0; next } sec == "## Progress" && / ran \/autonomous — no PR: / {
        c = $0; sub(/^.* ran \/autonomous — no PR: /, "", c); own = (index(c, "left for the owner") > 0)
        sub(/[ ;(].*/, "", c); seen[c]++; last = c }
      END { if (last != "") printf "%s %d %d", last, seen[last], own }' "$1" 2>/dev/null)"
  fi
  [ -n "$tok" ] || tok=unknown
  if [ "${own:-0}" = 1 ]; then
    printf 'its driver stopped this pass (%s; the phase left a PR open for the owner) — the owner decides; a resume is lane-launch --resume-run %s' "$tok" "$2"
  elif [ "${n:-1}" -gt 1 ]; then
    printf 'its driver stopped this pass (%s, %s times) — the owner decides; a resume is lane-launch --resume-run %s' "$tok" "$n" "$2"
  else
    printf 'its driver stopped this pass (%s), so a continued session only re-reads that stop — resume once with lane-launch --resume-run %s' "$tok" "$2"
  fi
}
# _lanes_continue_sig <lane_dir> <run_id> — a fingerprint of the lane driver's pending instruction (cksum of its
# pending_text), or exit 1 when the sidecar has none.
_lanes_continue_sig() {
  local t; t="$(jq -r '.pending_text // empty' "$1/.supervisor/automate/$2.next-step.json" 2>/dev/null)" || return 1
  [ -n "$t" ] || return 1
  printf '%s' "$t" | cksum | awk '{ print $1 "-" $2 }'
}
# _lanes_continue_unrun <lane_dir> <run_id> — exit 0 when the lane's last `--continue` left its driver's pending
# instruction exactly as it found it: `<lane_dir>.continued` (written by that --continue) holds the same fingerprint.
# The fixed continue message is decision-free, so a resumed session that decides on its own not to run the step
# (run automate-2026-12-17-202218, lane L7: "still on hold" from its own conversation, its re-pick's Launch Pad spawn
# pending since 2026-12-19) ends with nothing changed, and another --continue does the same. The second line,
# `resume-run`, is written by a --resume-run launch made while the fingerprint still matched.
_lanes_continue_unrun() {
  local f="$1.continued" s
  [ -s "$f" ] || return 1
  s="$(_lanes_continue_sig "$1" "$2")" || return 1
  [ "$(head -n 1 "$f")" = "$s" ]
}
# _lanes_continue_unrun_reason <lane_dir> <run_id> — what to do about it: --resume-run, which reaches RECONCILE and
# re-picks (and with it every step a re-pick runs, the RUN-entry asks included); after a --resume-run that still
# left the same step unrun, the owner decides.
_lanes_continue_unrun_reason() {
  if [ "$(sed -n 2p "$1.continued" 2>/dev/null)" = resume-run ]; then
    printf 'its driver'"'"'s pending step stayed unrun after a --continue and a --resume-run — the owner decides; a resume is lane-launch --resume-run %s' "$2"
  else
    printf 'its last --continue ended with its driver'"'"'s pending step unrun, so another would do the same — resume once with lane-launch --resume-run %s' "$2"
  fi
}
# _lanes_stalled_reason <lane_dir> <run_id> <runfile> <pr or empty> <stream log> <now> — a `stalled` lane's reason,
# which names the one resume that does anything for it.
_lanes_stalled_reason() {
  local rs
  if _lanes_driver_stopped "$1" "$2"; then _lanes_stopped_reason "$3" "$2" "$4"; return 0; fi
  if _lanes_continue_unrun "$1" "$2"; then _lanes_continue_unrun_reason "$1" "$2"; return 0; fi
  if rs="$(_lanes_resume_in_flight "$5" "$1/.supervisor/inbox" "$6" any)"; then
    printf 'process gone after answer %s, no resumed process — resume once with lane-launch --continue' "$rs"
  else
    printf 'process gone, run file not parked, no pending question — resume once with lane-launch --continue'
  fi
}
# _lanes_no_pr_stop_cause <runfile> — the reason token of the run's last `parked no_pr_stop — <reason>` line.
_lanes_no_pr_stop_cause() {
  awk '/^## / { sec = $0; next } sec == "## Progress" && / parked no_pr_stop — / { c = $0; sub(/^.* parked no_pr_stop [^ ]+ /, "", c); sub(/[; ].*/, "", c) }
    END { printf "%s", (c == "" ? "unknown" : c) }' "$1" 2>/dev/null
}
