#!/usr/bin/env bash
# lane-sampler.sh — fleet-health sampler for an `/automate --parallel N` wave: every interval it
# appends ONE line to the wave's fleet log with CI-slot holders/waiters, load, swap, free memory,
# per-lane RSS attributed by working directory, and the share of RSS and CPU that is NOT from a
# lane; it runs the memory guard (the trip file the launch guard reads) and notifies the owner once
# per crossing. Started by the coordinator as its own child when a wave starts; it exits by itself
# when that coordinator dies. Port of the S2 operator prototype, with Linux readers added.
#
# usage: lane-sampler.sh --parent-run-id <id> --parent-pid <pid> [--root <primary>]
#                        [--interval S] [--max-samples N] [--fleet-log <path>]
#          the loop (sampler_loop). ALWAYS exits 0 once running (observation emitter, fail-SAFE);
#          exit 2 only on a usage error. Stops when --parent-pid is gone (pid dead, or its start
#          time no longer matches the one read at startup — a recycled pid is not the parent).
#          Registers itself once at start (proc-registry.sh register, kind lane, --owner-pid the
#          coordinator; fail-safe) so the registry's unregistered-process scan does not count it.
#        lane-sampler.sh --run-scoped --parent-run-id <id> [--root <primary>] [--interval S] …
#          the same loop with NO coordinator pid: for a coordinator a host wakes as a fresh session per
#          step (Studio), whose pid is dead by the time a wave runs. It samples while the run's lane
#          table holds a LIVE lane — state held_for_load, or a recorded pid that still runs with the
#          recorded pid start time — and stops (reason=no_live_lane) once none does. ONE per run: it
#          holds <id>.sampler (`<pid>\t<start time>`); a start while a live holder has it prints
#          `lane-sampler: already running (pid <p>)` and exits 0, so every launch may ensure it.
#          `automate-lanes.sh lane-launch` starts it after each spawn of an N > 1 lane. Registers
#          itself with no --owner-pid. --parent-pid and --run-scoped are exclusive.
#        lane-sampler.sh --once --parent-run-id <id> [--root <primary>]
#          print one sample line (sampler_line) on stdout; no append, no guard, no notification.
#        lane-sampler.sh --help   this header
#
# FILES            (all under <root>/.supervisor/automate/, <id> = the parent run id)
#                  <id>.sampler          --run-scoped only: the one sampler's `<pid>\t<start time>`;
#                                        removed by that sampler on exit.
#                  <id>.lanes            INPUT, the coordinator's lane table (TSV: lane, path, item,
#                                        run_id, pid, pid start time, session_id, state,
#                                        last_launch_utc, blocked_reason). Lanes come from here only;
#                                        a blank line, a `#` line or a `lane` header row is skipped.
#                  <id>.fleet.log        OUTPUT, one sample line per interval (--fleet-log overrides).
#                                        Every line is a sample — start/stop notes go to stderr, so
#                                        "the last line" is always the latest reading.
#                  <id>.memory-pressure  OUTPUT, the memory-guard trip file: line 1 `tripped_utc: <ts>`,
#                                        line 2 `sample: <the triggering sample line>`, line 3
#                                        `sampler_pid: <this sampler's pid>`. Written when the guard
#                                        trips, removed when it clears, and removed when this sampler
#                                        is stopped (TERM / INT / HUP) while the file names it. It
#                                        holds `automate-lanes.sh lane-launch` and every lane resume
#                                        while its sampler is alive (automate-lanes.d/common.sh
#                                        _lanes_trip_live: a file naming a dead pid holds nothing; one
#                                        with no `sampler_pid:` line holds). A sampler that starts
#                                        while the file exists adopts it (tripped), re-points line 3
#                                        at itself, and clears it by the same rule.
# LINE             `<UTC ts> key=value …`, space separated; a value that cannot be read is `unknown`:
#                  holders waiters        live CI-slot holders / waiters (`ci-slot.sh status`)
#                  load1 load_state       from machine-load.sh --json (load_state = load1 against its
#                                         busy_at / overloaded_at: ok | busy | overloaded)
#                  mem_pressure           machine-load.sh's memory verdict
#                  swap_used_mb free_mb   macOS `sysctl -n vm.swapusage` + `vm_stat` Pages free (page
#                                         size read from vm_stat's own header); Linux /proc/meminfo
#                                         SwapTotal - SwapFree and MemAvailable
#                  keep_awake             held | not_held (macOS: a `caffeinate` process) | na
#                  rss_mb.<lane> procs.<lane>   per lane, summed RSS and count of every process whose
#                                         cwd is the lane path or below it (match by cwd, NOT argv —
#                                         `claude -p`'s argv carries no lane path). cwd: macOS
#                                         `lsof -a -d cwd -Fpn`, Linux `/proc/<pid>/cwd`.
#                  lane_rss_mb nonlane_rss_mb nonlane_rss_pct   all lanes vs everything else
#                  nonlane_load_pct       share of summed `ps` %CPU from processes outside every lane
#                  memory_guard           ok | pressured:<streak> | tripped
# MEMORY GUARD     a sample is PRESSURED when free_mb < LOOMWRIGHT_LANE_MEM_FREE_MB (default 512)
#                  AND swap_used_mb grew since the previous sample. LOOMWRIGHT_LANE_MEM_SAMPLES
#                  (default 3) consecutive pressured samples trip the guard (trip file written, owner
#                  notified once); the same number of consecutive non-pressured samples clear it (file
#                  removed). A sample with free or swap unreadable is neutral: it resets the pressured
#                  streak and does not count toward clearing. Never kills anything — the launch guard
#                  only stops STARTING.
# CROSSINGS        each notifies ONCE per crossing (notify-desktop.sh + send-webhook.sh, both
#                  fail-safe; gate types lane_load_busy, lane_load_overloaded, lane_memory_pressure,
#                  lane_keep_awake_lost): load_state rising into busy (from ok) or into overloaded
#                  (from ok or busy); the level is latched, so falling back from overloaded to busy
#                  and rising again does not re-notify — only a return to ok re-arms both (no flapping
#                  at a threshold), and an unreadable load keeps the previous level; the memory guard
#                  tripping;
#                  keep-awake going from held to not held (never at start: keep-awake is optional).
# HOLD RULE        after each sample, `automate-hold.sh tick-run <parent runfile>` evaluates the owner's
#                  hold rule for this wave's run (no rule ⇒ nothing; the streaks persist in
#                  <run_id>.hold-streak and share tick's per-run lock, so the two evaluators never both
#                  enter or release). LOOMWRIGHT_HOLD_CMD names the script.
# SEAMS            (tests) LOOMWRIGHT_LANE_SAMPLER_OS=darwin|linux (default uname -s);
#                  LOOMWRIGHT_LANE_SAMPLER_{SYSCTL,VM_STAT,LSOF,PS,PGREP} name the commands;
#                  LOOMWRIGHT_LANE_SAMPLER_PROC names the /proc dir; LOOMWRIGHT_MACHINE_LOAD_CMD the
#                  load reader (as ci-slot.sh); LOOMWRIGHT_LANE_SAMPLER_CI_SLOT the slot helper;
#                  LOOMWRIGHT_LANE_SAMPLER_NOTIFIER_DIR the dir holding the two notifiers;
#                  LOOMWRIGHT_LANE_KEEPAWAKE_PROC the keep-awake process name (empty ⇒ na).
#                  LOOMWRIGHT_LANE_SAMPLER_INTERVAL is the default --interval (10).
#                  LOOMWRIGHT_LANE_SAMPLER_LOCK_TRIES: --run-scoped slot-lock tries, 0.1 s apart (default 50).
#
# Honest limits: (1) load average is not per process, so the non-lane LOAD share is a proxy — the
# share of `ps` %CPU (a decaying average on macOS, a lifetime average on Linux procps). (2) a
# process that changed directory out of its lane is not attributed to it. (3) macOS "Pages free"
# is low on a healthy Mac, which is why the guard also needs swap growth. (4) `lsof` cannot see the
# cwd of another user's processes without privileges; those count as non-lane.
# Self-test: loomwright/scripts/test-lane-sampler.sh. Portability: bash 3.2 safe, BSD + GNU userland.
set -uo pipefail
export LC_ALL=C   # this process's own number parsing/printing (comma-decimal locales), as machine-load.sh

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
note() { echo "lane-sampler: $*" >&2; }
usage_die() { echo "lane-sampler: $* (try --help)" >&2; exit 2; }
# fld KEY LINE — the value of KEY=… in a sample line (empty when absent).
fld() { awk -v k="$1=" '{ for (i = 1; i <= NF; i++) if (index($i, k) == 1) { print substr($i, length(k) + 1); exit } }' <<<"$2"; }

OS="${LOOMWRIGHT_LANE_SAMPLER_OS:-}"
if [ -z "$OS" ]; then case "$(uname -s 2>/dev/null)" in Darwin) OS=darwin ;; Linux) OS=linux ;; *) OS=other ;; esac; fi
SYSCTL="${LOOMWRIGHT_LANE_SAMPLER_SYSCTL:-sysctl}"
VM_STAT="${LOOMWRIGHT_LANE_SAMPLER_VM_STAT:-vm_stat}"
LSOF="${LOOMWRIGHT_LANE_SAMPLER_LSOF:-lsof}"
PS="${LOOMWRIGHT_LANE_SAMPLER_PS:-ps}"
PGREP="${LOOMWRIGHT_LANE_SAMPLER_PGREP:-pgrep}"
PROC="${LOOMWRIGHT_LANE_SAMPLER_PROC:-/proc}"
LOAD_CMD="${LOOMWRIGHT_MACHINE_LOAD_CMD:-$HERE/machine-load.sh}"
CI_SLOT="${LOOMWRIGHT_LANE_SAMPLER_CI_SLOT:-$HERE/ci-slot.sh}"
HOLD="${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}"
NOTIFIER_DIR="${LOOMWRIGHT_LANE_SAMPLER_NOTIFIER_DIR:-$HERE}"
if [ "${LOOMWRIGHT_LANE_KEEPAWAKE_PROC+set}" = set ]; then KEEPAWAKE="$LOOMWRIGHT_LANE_KEEPAWAKE_PROC"
elif [ "$OS" = darwin ]; then KEEPAWAKE=caffeinate; else KEEPAWAKE=""; fi
MEM_FREE_MB="${LOOMWRIGHT_LANE_MEM_FREE_MB:-512}"; is_uint "$MEM_FREE_MB" || MEM_FREE_MB=512
LOCK_TRIES="${LOOMWRIGHT_LANE_SAMPLER_LOCK_TRIES:-50}"; is_uint "$LOCK_TRIES" && [ "$LOCK_TRIES" -gt 0 ] || LOCK_TRIES=50
MEM_SAMPLES="${LOOMWRIGHT_LANE_MEM_SAMPLES:-3}"; is_uint "$MEM_SAMPLES" && [ "$MEM_SAMPLES" -gt 0 ] || MEM_SAMPLES=3

# ---- readers (each prints a value or `unknown`; never fails) -------------------------------------

read_slots() {   # "<holders> <waiters>"
  local st
  st="$(cd "$ROOT" 2>/dev/null && bash "$CI_SLOT" status 2>/dev/null)"
  if [ -z "$st" ]; then echo "unknown unknown"; return 0; fi
  printf '%s\n' "$st" | awk '/^holder:/ { h++ } /^waiter:/ { w++ } END { printf "%d %d\n", h, w }'
}

read_load() {    # "<load1> <load_state> <mem_pressure>"
  local j l b o m
  j="$(bash "$LOAD_CMD" --json 2>/dev/null)"
  l="$(printf '%s' "$j" | sed -n 's/.*"load1":\([0-9.]*\)[,}].*/\1/p')"
  b="$(printf '%s' "$j" | sed -n 's/.*"busy_at":\([0-9.]*\)[,}].*/\1/p')"
  o="$(printf '%s' "$j" | sed -n 's/.*"overloaded_at":\([0-9.]*\)[,}].*/\1/p')"
  m="$(printf '%s' "$j" | sed -n 's/.*"mem_pressure":"\([a-z]*\)".*/\1/p')"
  local s=unknown
  if [ -n "$l" ] && [ -n "$b" ] && [ -n "$o" ]; then
    s="$(awk -v l="$l" -v b="$b" -v o="$o" 'BEGIN { print (l >= o) ? "overloaded" : (l >= b) ? "busy" : "ok" }')"
  fi
  echo "${l:-unknown} $s ${m:-unknown}"
}

read_mem() {     # "<swap_used_mb> <free_mb>"
  local sw="" fr=""
  case "$OS" in
    darwin)
      # `total = 3072.00M  used = 2237.56M  free = 834.44M  (encrypted)` — M or G suffix.
      sw="$("$SYSCTL" -n vm.swapusage 2>/dev/null | awk '{ for (i = 1; i <= NF; i++) if ($i == "used" && $(i+1) == "=") {
              v = $(i+2); u = substr(v, length(v)); n = v + 0
              if (u == "G") n *= 1024; else if (u == "K") n /= 1024
              printf "%.0f\n", n; exit } }')"
      fr="$("$VM_STAT" 2>/dev/null | awk '/page size of/ { for (i = 1; i <= NF; i++) if ($i == "of") ps = $(i+1) + 0 }
              /^Pages free:/ { gsub(/\./, "", $3); f = $3 + 0; seen = 1 }
              END { if (seen && ps > 0) printf "%.0f\n", f * ps / 1048576 }')" ;;
    linux)
      sw="$(awk '/^SwapTotal:/ { t = $2; a++ } /^SwapFree:/ { f = $2; a++ } END { if (a == 2) printf "%.0f\n", (t - f) / 1024 }' "$PROC/meminfo" 2>/dev/null)"
      fr="$(awk '/^MemAvailable:/ { printf "%.0f\n", $2 / 1024; exit }' "$PROC/meminfo" 2>/dev/null)" ;;
  esac
  is_uint "$sw" || sw=unknown
  is_uint "$fr" || fr=unknown
  echo "$sw $fr"
}

read_keepawake() {
  [ -n "$KEEPAWAKE" ] || { echo na; return 0; }
  if "$PGREP" -x "$KEEPAWAKE" >/dev/null 2>&1; then echo held; else echo not_held; fi
}

# cwd_map OUT — "<pid>\t<cwd>" for every process whose cwd is readable.
cwd_map() {
  local out="$1" d c
  : > "$out"
  case "$OS" in
    darwin)
      "$LSOF" -a -d cwd -Fpn 2>/dev/null | awk '/^p/ { p = substr($0, 2) } /^n/ { if (p != "") print p "\t" substr($0, 2) }' > "$out" ;;
    linux)
      for d in "$PROC"/[0-9]*; do
        [ -L "$d/cwd" ] || continue
        c="$(readlink "$d/cwd" 2>/dev/null)" || continue
        # A cwd removed under a live process reads back as "<path> (deleted)". Strip the suffix so
        # the process still attributes to the lane whose path prefixes it (e.g. a straggler left
        # after lane-remove is still lane-owned memory, not non-lane load). A real directory whose
        # name ends in " (deleted)" is indistinguishable here; that is accepted.
        c="${c% (deleted)}"
        [ -n "$c" ] && printf '%s\t%s\n' "${d##*/}" "$c" >> "$out"
      done ;;
  esac
  return 0
}

# lane_list OUT — "<lane>\t<canonical path>" from the lane table (lane names sanitised for the line).
lane_list() {
  local out="$1" lane path rest p
  : > "$out"
  [ -f "$LANES" ] || return 0
  while IFS="$(printf '\t')" read -r lane path rest || [ -n "${lane:-}" ]; do
    case "$lane" in ''|'#'*|lane) continue ;; esac
    [ -n "${path:-}" ] || continue
    lane="$(printf '%s' "$lane" | tr -c 'A-Za-z0-9_.-' '_')"
    p="$(cd "$path" 2>/dev/null && pwd -P)" || p=""
    [ -n "$p" ] || p="${path%/}"
    printf '%s\t%s\n' "$lane" "$p" >> "$out"
  done < "$LANES"
  return 0
}

# sampler_line — one sample line on stdout (reads only; temp files under $TMPD).
sampler_line() {
  local slots load mem ka
  slots="$(read_slots)"; load="$(read_load)"; mem="$(read_mem)"; ka="$(read_keepawake)"
  lane_list "$TMPD/lanes"
  cwd_map "$TMPD/cwd"
  "$PS" -A -o pid= -o rss= -o pcpu= 2>/dev/null | awk '$1 ~ /^[0-9]+$/ { print $1 "\t" $2 "\t" $3 }' > "$TMPD/ps"
  local procs
  # FILENAME, not an FNR counter: an empty lane table or cwd map must not shift the files.
  procs="$(awk -F'\t' -v lf="$TMPD/lanes" -v cf="$TMPD/cwd" '
    FILENAME == lf { n++; name[n] = $1; path[n] = $2; next }
    FILENAME == cf { cwd[$1] = $2; next }
    { rows++; rss = $2 + 0; cpu = $3 + 0; trss += rss; tcpu += cpu; c = ($1 in cwd) ? cwd[$1] : ""
             if (c == "") next
             for (i = 1; i <= n; i++) if (c == path[i] || index(c, path[i] "/") == 1) {
               lr[i] += rss; lp[i]++; lrss += rss; lcpu += cpu; break } }
    END {
      out = ""
      for (i = 1; i <= n; i++) out = out sprintf(" rss_mb.%s=%s procs.%s=%s", name[i], rows ? sprintf("%.0f", lr[i] / 1024) : "unknown", name[i], rows ? lp[i] + 0 : "unknown")
      if (rows) {
        out = out sprintf(" lane_rss_mb=%.0f nonlane_rss_mb=%.0f", lrss / 1024, (trss - lrss) / 1024)
        out = out (trss > 0 ? sprintf(" nonlane_rss_pct=%.1f", 100 * (trss - lrss) / trss) : " nonlane_rss_pct=unknown")
        out = out (tcpu > 0 ? sprintf(" nonlane_load_pct=%.1f", 100 * (tcpu - lcpu) / tcpu) : " nonlane_load_pct=unknown")
      } else out = out " lane_rss_mb=unknown nonlane_rss_mb=unknown nonlane_rss_pct=unknown nonlane_load_pct=unknown"
      print out
    }' "$TMPD/lanes" "$TMPD/cwd" "$TMPD/ps" 2>/dev/null)"
  set -- $slots; local h="$1" w="$2"
  set -- $load; local l1="$1" ls="$2" mp="$3"
  set -- $mem; local sw="$1" fr="$2"
  printf '%s holders=%s waiters=%s load1=%s load_state=%s mem_pressure=%s swap_used_mb=%s free_mb=%s keep_awake=%s%s\n' \
    "$(utc)" "$h" "$w" "$l1" "$ls" "$mp" "$sw" "$fr" "$ka" "$procs"
}

# ---- notifications, guard, loop ------------------------------------------------------------------

notify() {   # notify <gate_type> <message> — desktop + webhook, both fail-safe; never fails.
  local gt="$1" msg="$2" payload=""
  if command -v jq >/dev/null 2>&1; then
    payload="$(jq -cn --arg t "$gt" --arg m "$msg" '{hook_event_name:"Notification",notification_type:$t,message:$m}' 2>/dev/null)"
  fi
  [ -n "$payload" ] && [ -f "$NOTIFIER_DIR/notify-desktop.sh" ] &&
    printf '%s' "$payload" | bash "$NOTIFIER_DIR/notify-desktop.sh" >/dev/null 2>&1 </dev/null
  [ -f "$NOTIFIER_DIR/send-webhook.sh" ] &&
    bash "$NOTIFIER_DIR/send-webhook.sh" --event-type gate --gate-type "$gt" --context "$msg" >/dev/null 2>&1 </dev/null
  return 0
}

# parent_alive — the parent pid lives (and is not a zombie) AND still has the start time read at
# startup. `kill -0` also succeeds for an exited-but-unreaped zombie, so a `ps` stat beginning with
# Z counts as dead; an unreadable stat stays neutral (the pid + start-time check still decides).
parent_alive() {
  kill -0 "$PARENT_PID" 2>/dev/null || return 1
  case "$("$PS" -o stat= -p "$PARENT_PID" 2>/dev/null | tr -d ' ')" in Z*) return 1 ;; esac
  [ -z "$PARENT_START" ] && return 0
  [ "$("$PS" -o lstart= -p "$PARENT_PID" 2>/dev/null)" = "$PARENT_START" ]
}

# lstart_of <pid> — the pid's start time as the lane table records it (runs of spaces squeezed, trimmed).
lstart_of() { "$PS" -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//'; }

# run_live — --run-scoped: 0 while the lane table holds a live lane: state held_for_load (it waits for
# admission; the memory guard decides it), or a recorded pid (col 5) that runs with the recorded start
# time (col 6). Columns: lane, path, item, run_id, pid, pid_start, session_id, state, … (FILES above).
run_live() {
  local lane path item rid pid st sid state rest
  [ -f "$LANES" ] || return 1
  while IFS="$(printf '\t')" read -r lane path item rid pid st sid state rest || [ -n "${lane:-}" ]; do
    case "$lane" in ''|'#'*|lane) continue ;; esac
    case "${state:-}" in removed|abandoned) continue ;; held_for_load) return 0 ;; esac
    is_uint "${pid:-}" && [ "$pid" -gt 0 ] || continue
    kill -0 "$pid" 2>/dev/null || continue
    [ "$(lstart_of "$pid")" = "$st" ] && return 0
  done < "$LANES"
  return 1
}

# alive — the loop's keep-going test: the coordinator pid (--parent-pid) or a live lane (--run-scoped).
alive() { if [ "$SCOPED" -eq 1 ]; then run_live; else parent_alive; fi; }

# claim_slot — --run-scoped: take <id>.sampler unless a live sampler holds it (same pid start time, a
# lane-sampler command line). 0 = this process holds it; 1 = another runs (printed). Under an O_EXCL lock file; a
# lock left over a minute by a killed start is stale and taken over once.
claim_slot() {
  local lk="$SLOT.lock" i=0 hp hs
  mkdir -p "$AD" 2>/dev/null   # mkdir-ok: the automate dir itself, not a lock
  while ! ( set -C; : > "$lk" ) 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -ge "$LOCK_TRIES" ]; then
      [ -n "$(find "$lk" -mmin +1 2>/dev/null)" ] && { rm -f "$lk" 2>/dev/null; i=0; continue; }
      note "slot lock $lk busy — not sampling"; return 1
    fi
    sleep 0.1
  done
  if [ -f "$SLOT" ]; then
    IFS="$(printf '\t')" read -r hp hs < "$SLOT" 2>/dev/null
    if is_uint "${hp:-}" && [ "$hp" != "$$" ] && kill -0 "$hp" 2>/dev/null && [ "$(lstart_of "$hp")" = "${hs:-}" ] &&
       grep -q 'lane-sampler' < <("$PS" -o command= -p "$hp" 2>/dev/null); then
      rm -f "$lk" 2>/dev/null; echo "lane-sampler: already running (pid $hp)"; return 1
    fi
  fi
  printf '%s\t%s\n' "$$" "$(lstart_of "$$")" > "$SLOT.tmp.$$" 2>/dev/null && mv -f "$SLOT.tmp.$$" "$SLOT" 2>/dev/null
  rm -f "$SLOT.tmp.$$" "$lk" 2>/dev/null
  return 0
}

# release_slot — on exit, remove <id>.sampler only when it names this process.
release_slot() {
  [ "$SCOPED" -eq 1 ] && [ -n "${SLOT:-}" ] && [ -f "$SLOT" ] || return 0
  [ "$(cut -f1 "$SLOT" 2>/dev/null | head -n 1)" = "$$" ] && rm -f "$SLOT" 2>/dev/null
  return 0
}

write_trip() {   # write_trip <sample line> — atomic, same dir.
  local t="$TRIP.tmp.$$"
  mkdir -p "$(dirname "$TRIP")" 2>/dev/null
  { printf 'tripped_utc: %s\n' "$(utc)"; printf 'sample: %s\n' "$1"; printf 'sampler_pid: %s\n' "$$"; } > "$t" 2>/dev/null && mv -f "$t" "$TRIP" 2>/dev/null
  rm -f "$t" 2>/dev/null
  return 0
}

adopt_trip() {   # adopt_trip — an adopted trip file names THIS sampler (its other lines kept); atomic, same dir.
  local t="$TRIP.tmp.$$"
  { awk '!/^sampler_pid:/' "$TRIP"; printf 'sampler_pid: %s\n' "$$"; } > "$t" 2>/dev/null && mv -f "$t" "$TRIP" 2>/dev/null
  rm -f "$t" 2>/dev/null
  return 0
}

release_trip() {   # release_trip — on a stop signal, remove the trip file only when it names this sampler.
  [ -n "${TRIP:-}" ] && [ -f "$TRIP" ] || return 0
  [ "$(awk '/^sampler_pid:/ { sub(/^sampler_pid:[[:space:]]*/, ""); print; exit }' "$TRIP" 2>/dev/null)" = "$$" ] || return 0
  rm -f "$TRIP" 2>/dev/null
  return 0
}

sampler_loop() {
  local n=0 line sw fr ls ka tripped=0 pstreak=0 cstreak=0 prev_sw="" load_level=0 prev_ka="" guard nl
  [ -f "$TRIP" ] && { tripped=1; adopt_trip; }
  mkdir -p "$(dirname "$FLEET")" 2>/dev/null
  if [ "$SCOPED" -eq 1 ]; then note "start $(utc) pid=$$ run-scoped log=$FLEET"
  else note "start $(utc) pid=$$ parent=$PARENT_PID log=$FLEET"; fi
  while alive; do
    line="$(sampler_line)"
    sw="$(fld swap_used_mb "$line")"; fr="$(fld free_mb "$line")"
    ls="$(fld load_state "$line")"; ka="$(fld keep_awake "$line")"
    # memory guard
    if is_uint "$sw" && is_uint "$fr"; then
      if [ "$fr" -lt "$MEM_FREE_MB" ] && is_uint "$prev_sw" && [ "$sw" -gt "$prev_sw" ]; then
        pstreak=$((pstreak + 1)); cstreak=0
      else pstreak=0; cstreak=$((cstreak + 1)); fi
      prev_sw="$sw"
    else pstreak=0; prev_sw=""; fi
    if [ "$tripped" -eq 0 ] && [ "$pstreak" -ge "$MEM_SAMPLES" ]; then
      tripped=1; cstreak=0; guard=tripped
    elif [ "$tripped" -eq 1 ] && [ "$cstreak" -ge "$MEM_SAMPLES" ]; then
      tripped=0; rm -f "$TRIP" 2>/dev/null; note "memory guard cleared $(utc)"
      guard=ok
    elif [ "$tripped" -eq 1 ]; then guard=tripped
    elif [ "$pstreak" -gt 0 ]; then guard="pressured:$pstreak"
    else guard=ok; fi
    line="$line memory_guard=$guard"
    printf '%s\n' "$line" >> "$FLEET" 2>/dev/null
    # the owner's hold rule (automate-hold.sh tick-run): evaluated once per sample for this wave's parent run; no
    # rule ⇒ nothing. Fail SAFE: it never stops the sampler
    [ -f "$HOLD" ] && [ -f "$AD/$RUN_ID.md" ] && bash "$HOLD" tick-run "$AD/$RUN_ID.md" </dev/null >/dev/null 2>&1
    if [ "$guard" = tripped ] && [ ! -f "$TRIP" ]; then
      write_trip "$line"
      notify lane_memory_pressure "lane wave $RUN_ID: memory guard tripped (free ${fr} MB, swap ${sw} MB growing) — no new lanes start until it clears; running lanes are left alone"
    fi
    # load crossings
    case "$ls" in
      overloaded) nl=2 ;; ok) nl=0 ;;
      busy) nl=1; [ "$load_level" -eq 2 ] && nl=2 ;;   # latched: overloaded re-arms only via ok
      *) nl="$load_level" ;;
    esac
    if [ "$nl" -eq 2 ] && [ "$load_level" -lt 2 ]; then
      notify lane_load_overloaded "lane wave $RUN_ID: machine load overloaded (load1 $(fld load1 "$line"), non-lane CPU share $(fld nonlane_load_pct "$line")%) — launches held"
    elif [ "$nl" -eq 1 ] && [ "$load_level" -eq 0 ]; then
      notify lane_load_busy "lane wave $RUN_ID: machine load busy (load1 $(fld load1 "$line"), non-lane CPU share $(fld nonlane_load_pct "$line")%) — launches staggered"
    fi
    load_level="$nl"
    # keep-awake lost
    if [ "$prev_ka" = held ] && [ "$ka" = not_held ]; then
      notify lane_keep_awake_lost "lane wave $RUN_ID: keep-awake ($KEEPAWAKE) is no longer held — the machine may sleep"
    fi
    case "$ka" in held|not_held) prev_ka="$ka" ;; esac
    n=$((n + 1))
    if [ "$MAX_SAMPLES" -gt 0 ] && [ "$n" -ge "$MAX_SAMPLES" ]; then note "stop $(utc) reason=max_samples"; return 0; fi
    local s=0
    while [ "$s" -lt "$INTERVAL" ]; do alive || break; sleep 1; s=$((s + 1)); done
  done
  if [ "$SCOPED" -eq 1 ]; then note "stop $(utc) reason=no_live_lane"; else note "stop $(utc) reason=parent_gone"; fi
  return 0
}

# ---- CLI -----------------------------------------------------------------------------------------

RUN_ID=""; PARENT_PID=""; ROOT=""; INTERVAL="${LOOMWRIGHT_LANE_SAMPLER_INTERVAL:-10}"; MAX_SAMPLES=0; FLEET=""; ONCE=0; SCOPED=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help) awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    --parent-run-id) [ "$#" -ge 2 ] || usage_die "--parent-run-id needs a value"; RUN_ID="$2"; shift 2 ;;
    --parent-pid) [ "$#" -ge 2 ] || usage_die "--parent-pid needs a value"; PARENT_PID="$2"; shift 2 ;;
    --root) [ "$#" -ge 2 ] || usage_die "--root needs a value"; ROOT="$2"; shift 2 ;;
    --interval) [ "$#" -ge 2 ] || usage_die "--interval needs a value"; INTERVAL="$2"; shift 2 ;;
    --max-samples) [ "$#" -ge 2 ] || usage_die "--max-samples needs a value"; MAX_SAMPLES="$2"; shift 2 ;;
    --fleet-log) [ "$#" -ge 2 ] || usage_die "--fleet-log needs a value"; FLEET="$2"; shift 2 ;;
    --once) ONCE=1; shift ;;
    --run-scoped) SCOPED=1; shift ;;
    *) usage_die "unknown argument: $1" ;;
  esac
done
[ -n "$RUN_ID" ] || usage_die "--parent-run-id is required"
case "$RUN_ID" in */*|.*) usage_die "--parent-run-id must be a plain run id, got '$RUN_ID'" ;; esac
is_uint "$INTERVAL" || usage_die "--interval must be a whole number of seconds, got '$INTERVAL'"
is_uint "$MAX_SAMPLES" || usage_die "--max-samples must be a whole number, got '$MAX_SAMPLES'"
if [ "$SCOPED" -eq 1 ]; then
  [ -z "$PARENT_PID" ] || usage_die "--run-scoped takes no --parent-pid (it follows the lane table, not a coordinator)"
  [ "$ONCE" -eq 0 ] || usage_die "--run-scoped and --once are exclusive"
elif [ "$ONCE" -eq 0 ]; then
  is_uint "$PARENT_PID" && [ "$PARENT_PID" -gt 0 ] || usage_die "--parent-pid is required (the coordinator pid), or --run-scoped"
fi
[ -n "$ROOT" ] || ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
AD="$ROOT/.supervisor/automate"
LANES="$AD/$RUN_ID.lanes"
TRIP="$AD/$RUN_ID.memory-pressure"
[ -n "$FLEET" ] || FLEET="$AD/$RUN_ID.fleet.log"
SLOT="$AD/$RUN_ID.sampler"

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/lane-sampler.XXXXXX" 2>/dev/null)" || { note "cannot create a temp dir — not sampling"; exit 0; }
trap 'release_slot; rm -rf "$TMPD"' EXIT
# A stopped sampler (reaped, or killed with its coordinator) holds no lane: its trip file goes with it.
trap 'release_trip; exit 0' TERM INT HUP

if [ "$ONCE" -eq 1 ]; then sampler_line; exit 0; fi
if [ "$SCOPED" -eq 1 ]; then
  run_live || { note "no live lane in $LANES — not sampling"; exit 0; }
  claim_slot || exit 0
  bash "$HERE/proc-registry.sh" register --pid "$$" --kind lane --repo "$ROOT" \
    --run-id "$RUN_ID" --purpose "lane-sampler.sh --run-scoped of wave $RUN_ID (exits by itself when no lane is live)" \
    --stop-hint "kill -TERM $$" </dev/null >/dev/null 2>&1 || :
  sampler_loop
  exit 0
fi
PARENT_START="$("$PS" -o lstart= -p "$PARENT_PID" 2>/dev/null)"
# Register this long-lived process (proc-registry.sh header) so `summary --scan` never counts the wanted
# sampler as an unregistered look-alike. Owned by the coordinator: orphaned the moment it dies (the
# loop then exits by itself), finished once this process exits. Fail-safe, fully redirected, never
# changes the run; no --expect, since this process has already exec'd its final command line.
if [ -n "$PARENT_START" ]; then
  bash "$HERE/proc-registry.sh" register --pid "$$" --kind lane --owner-pid "$PARENT_PID" --repo "$ROOT" \
    --run-id "$RUN_ID" --purpose "lane-sampler.sh of wave $RUN_ID (exits by itself when its coordinator dies)" \
    --stop-hint "kill -TERM $$" </dev/null >/dev/null 2>&1 || :
fi
sampler_loop
exit 0
