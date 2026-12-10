#!/usr/bin/env bash
# machine-health.sh — ONE read-only sample of this machine: load, CPUs, memory and swap, disk free per volume,
# and the heaviest processes, each with an OWNER. The one source the hold rule (automate-hold.sh), the
# janitor's checkout-orphans group and a host's health page read, so they never disagree about a number.
#
# usage: machine-health.sh --json [--top N] [--no-procs] [--root <checkout>]... [--disk <path>]...
#        machine-health.sh --owner-of <pid> [--root <checkout>]...
#          prints ONE line `<owner>\t<lstart>\t<cmd_hash>` for that pid (nothing when it is not running);
#          proc-registry.sh stop-unregistered --checkout-orphan re-checks a janitor row with it
#        machine-health.sh --help   this header
#   --json is the only output form. ALWAYS exit 0 on a reading, even an unreadable one (a value that could
#   not be read is null); exit 2 only on a usage error. Never signals, never waits on a process, writes
#   nothing but its own temp dir (removed on exit).
#
# THE DOCUMENT (docs/result-schemas/machine-health-json.md is the contract; schema_version 1):
#   load {load1, load5, load15} · cpus · admission (machine-load.sh --json, verbatim: Loomwright's own
#   admission state and its built-in busy_at / overloaded_at) · memory {pressure, pressure_source, total_mb,
#   free_mb, available_mb, compressed_mb, swap_used_mb, swap_total_mb} · disks [{mount, paths, total_mb,
#   free_mb, used_pct, warn}] (one per volume of $HOME, / and $TMPDIR, plus every --disk) · thresholds
#   {admission {busy_at, overloaded_at, source}, disk_warn_mb {value, source}, rule} · warnings
#   [`disk_low <mount> free=<n>MB below <n>MB`] · processes {state, note, seen} · top {by_cpu, by_rss}
#   (each N rows) · orphans (every checkout_orphan process) · checkouts (the known checkouts).
#   A process row: {pid, ppid, lstart, etime, etime_s, cpu_pct, rss_mb, tty, command (cut at 200 chars),
#   cwd, cmd_hash, owner}.
#
# OWNER (first match wins, walking the process and its ppid chain, at most 64 hops):
#   registered:<kind>        the pid, or an ancestor, is a live proc-registry.sh entry
#   ci_slot                  the pid, or an ancestor, holds a machine-wide CI slot (ci-slot.sh's holders dir)
#   lane:<run>/<L>           its cwd is a lane path (a `<checkout>/.supervisor/automate/<run>.lanes` row) or
#                            below it — by cwd, as lane-sampler.sh attributes
#   host_session:<pid>       it, or an ancestor, is a live host session (an executable whose basename is
#                            `claude`, its path rebuilt across spaces, or a `bg-pty-host` command: janitor's
#                            host rule), or a live host session's chain passes through it (a wrapper)
#   checkout_orphan:<path>   its cwd is inside a known checkout (<path>: the checkout, one of its
#                            `.claude/worktrees/*`, a `git worktree list` path or its `<checkout>-lanes/`
#                            folder), no live host session is on its chain, and it has NO controlling
#                            terminal (tty `??` / `?`): a process the owner runs in a terminal is theirs
#   other                    anything else
#   Known checkouts: every --root, every line of LOOMWRIGHT_KNOWN_CHECKOUTS (newline- or colon-separated; a
#   host passes its saved projects here), else the current directory's checkout.
#
# THRESHOLDS: machine-health judges nothing for the hold — the owner's rule does (automate-hold.sh rule; no
#   rule ships). It reports Loomwright's own built-in behaviour as facts: machine-load.sh's admission levels
#   (source `loomwright_default` unless LOOMWRIGHT_LOAD_BUSY / _OVERLOADED is set ⇒ `env`) and the disk WARN
#   level, LOOMWRIGHT_DISK_WARN_MB (default 10240): below it a disk is `warn: true` and one `disk_low`
#   warning is listed. A warning never holds anything; a disk holds a run only through the owner's rule
#   (`free_disk_mb_below`).
#
# READERS: load — macOS `sysctl -n vm.loadavg`, Linux /proc/loadavg; memory — macOS `sysctl hw.memsize`,
#   `vm_stat` (free, speculative, compressor pages) and `sysctl vm.swapusage`, Linux /proc/meminfo; pressure —
#   machine-load.sh's; disks — `df -kP`; processes — ONE `ps -A -ww -o pid=,ppid=,lstart=,etime=,%cpu=,rss=,
#   tty=,command=`; cwd — macOS `lsof -a -d cwd -Fpn`, Linux /proc/<pid>/cwd; registry — `proc-registry.sh
#   list`; CI holders — `${LOOMWRIGHT_MACHINE_STATE_DIR:-~/.local/state/loomwright/machine}/holders/<pid>`.
#   HERMETIC SCAN SKIP: under HERMETIC_TEST_ENV=1 with no LOOMWRIGHT_MH_PS_SNAPSHOT the process scan is
#   skipped (processes.state `skipped`), as janitor-report.sh and proc-registry.sh skip theirs.
#
# FIXTURE SEAMS (tests only): LOOMWRIGHT_MH_OS=darwin|linux · LOOMWRIGHT_MH_SYSCTL · LOOMWRIGHT_MH_VM_STAT ·
#   LOOMWRIGHT_MH_PROC (the /proc dir) · LOOMWRIGHT_MH_DF (the df command) · LOOMWRIGHT_MH_PS_SNAPSHOT (a file
#   in the ps format above) · LOOMWRIGHT_MH_CWD_FILE (`<pid>\t<cwd>` lines) · LOOMWRIGHT_MH_REGISTRY_LIST (a
#   file standing in for `proc-registry.sh list`) · LOOMWRIGHT_MACHINE_LOAD_CMD (machine-load.sh's seam).
#
# Honest limits: (1) attribution by cwd misses a process that changed directory or works elsewhere; (2) lsof
#   cannot read another user's cwd without privileges (those read cwd null); (3) macOS "free" memory is
#   misleading under compression — judge memory by `pressure`; (4) one sample is one moment.
# Self-test: loomwright/scripts/test-machine-health.sh. Portability: bash 3.2 safe, BSD + GNU userland.
set -uo pipefail
export LC_ALL=C   # every number this reader parses or prints; never reaches the caller

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
T="$(printf '\t')"

is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
is_num() { local re='^[0-9]+(\.[0-9]+)?$'; [[ "${1:-}" =~ $re ]]; }
usage_die() { echo "machine-health: $* (try --help)" >&2; exit 2; }

JSON=0; TOP=10; PROCS=1; OWNER_OF=""; ROOTS=""; DISKS=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h|--help) awk 'NR == 1 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "${BASH_SOURCE[0]}"; exit 0 ;;
    --json) JSON=1; shift ;;
    --top) [ "$#" -ge 2 ] && is_uint "$2" || usage_die "--top needs a whole number"; TOP="$2"; shift 2 ;;
    --no-procs) PROCS=0; shift ;;
    --root) [ "$#" -ge 2 ] && [ -n "$2" ] || usage_die "--root needs a value"; ROOTS="$ROOTS$2
"; shift 2 ;;
    --disk) [ "$#" -ge 2 ] && [ -n "$2" ] || usage_die "--disk needs a value"; DISKS="$DISKS$2
"; shift 2 ;;
    --owner-of) [ "$#" -ge 2 ] && is_uint "$2" || usage_die "--owner-of needs a pid"; OWNER_OF="$2"; shift 2 ;;
    *) usage_die "unknown argument: $1" ;;
  esac
done
[ "$JSON" = 1 ] || [ -n "$OWNER_OF" ] || usage_die "pass --json (the only output form) or --owner-of <pid>"
command -v "$JQ" >/dev/null 2>&1 || { [ "$JSON" = 1 ] && printf '{"schema_version":1,"error":"jq not found"}\n'; exit 0; }

OS="${LOOMWRIGHT_MH_OS:-}"
if [ -z "$OS" ]; then case "$(uname -s 2>/dev/null)" in Darwin) OS=darwin ;; Linux) OS=linux ;; *) OS=other ;; esac; fi
case "$OS" in darwin|linux) ;; *) OS=other ;; esac   # a closed set: no reader for a third OS, so its readings are null
SYSCTL="${LOOMWRIGHT_MH_SYSCTL:-sysctl}"
VM_STAT="${LOOMWRIGHT_MH_VM_STAT:-vm_stat}"
PROC="${LOOMWRIGHT_MH_PROC:-/proc}"
DF="${LOOMWRIGHT_MH_DF:-df}"
LOAD_CMD="${LOOMWRIGHT_MACHINE_LOAD_CMD:-$HERE/machine-load.sh}"
MD="${LOOMWRIGHT_MACHINE_STATE_DIR:-$HOME/.local/state/loomwright/machine}"
WARN_MB="${LOOMWRIGHT_DISK_WARN_MB:-}"; WARN_SRC=env
is_uint "$WARN_MB" || { WARN_MB=10240; WARN_SRC=loomwright_default; }

TMPD="$(mktemp -d "${TMPDIR:-/tmp}/machine-health.XXXXXX" 2>/dev/null)" || TMPD=""
cleanup() { [ -n "$TMPD" ] && rm -rf "$TMPD"; return 0; }
trap cleanup EXIT
[ -n "$TMPD" ] || { [ "$JSON" = 1 ] && printf '{"schema_version":1,"error":"no temp dir"}\n'; exit 0; }

# ---- numbers ----------------------------------------------------------------------------------------
num_or_null() { if is_num "${1:-}"; then printf '%s' "$1"; else printf 'null'; fi; }

read_load() {   # "<l1> <l5> <l15>" (each a number or empty)
  local raw=""
  case "$OS" in
    darwin) raw="$("$SYSCTL" -n vm.loadavg 2>/dev/null | tr -d '{}')" ;;
    linux) raw="$(awk '{ print $1, $2, $3; exit }' "$PROC/loadavg" 2>/dev/null)" ;;
  esac
  printf '%s\n' "$raw" | awk '{ printf "%s %s %s\n", $1, $2, $3 }'
}

read_memory() {   # TSV: total free available compressed swap_used swap_total (MB, "-" when unreadable)
  local tot="" fr="" av="" comp="" su="" st=""
  case "$OS" in
    darwin)
      tot="$("$SYSCTL" -n hw.memsize 2>/dev/null | awk '$1 ~ /^[0-9]+$/ { printf "%.0f", $1 / 1048576 }')"
      eval "$("$VM_STAT" 2>/dev/null | awk '
        /page size of/ { for (i = 1; i <= NF; i++) if ($i == "of") ps = $(i+1) + 0 }
        /^Pages free:/ { v = $3; gsub(/\./, "", v); f = v + 0; sf = 1 }
        /^Pages speculative:/ { v = $3; gsub(/\./, "", v); sp = v + 0 }
        /^Pages inactive:/ { v = $3; gsub(/\./, "", v); ia = v + 0 }
        /^Pages occupied by compressor:/ { v = $5; gsub(/\./, "", v); c = v + 0; sc = 1 }
        END { if (sf && ps > 0) { printf "fr=%.0f; av=%.0f; ", f * ps / 1048576, (f + sp + ia) * ps / 1048576 }
              if (sc && ps > 0) printf "comp=%.0f; ", c * ps / 1048576 }')"
      eval "$("$SYSCTL" -n vm.swapusage 2>/dev/null | awk '
        function mb(v,  u, n) { u = substr(v, length(v)); n = v + 0; if (u == "G") n *= 1024; else if (u == "K") n /= 1024; return n }
        { for (i = 1; i <= NF; i++) { if ($i == "total" && $(i+1) == "=") t = mb($(i+2)); if ($i == "used" && $(i+1) == "=") { u = mb($(i+2)); seen = 1 } } }
        END { if (seen) printf "su=%.0f; st=%.0f; ", u, t }')" ;;
    linux)
      eval "$(awk '/^MemTotal:/ { t = $2 } /^MemFree:/ { f = $2 } /^MemAvailable:/ { a = $2; sa = 1 }
        /^SwapTotal:/ { s = $2; ss++ } /^SwapFree:/ { sf = $2; ss++ }
        END { if (t) printf "tot=%.0f; fr=%.0f; ", t / 1024, f / 1024
              if (sa) printf "av=%.0f; ", a / 1024
              if (ss == 2) printf "su=%.0f; st=%.0f; ", (s - sf) / 1024, s / 1024 }' "$PROC/meminfo" 2>/dev/null)" ;;
  esac
  # "-" for an unreadable field: an empty one would collapse under the caller's IFS=<tab> read (tab is IFS white space)
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${tot:--}" "${fr:--}" "${av:--}" "${comp:--}" "${su:--}" "${st:--}"
}

# read_disks — TSV per distinct mount: mount total_mb free_mb used_pct path (one line per path asked)
read_disks() {
  local p paths
  paths="$(printf '%s\n%s\n%s\n%s' "${HOME:-}" "/" "${TMPDIR:-/tmp}" "$DISKS" | awk 'NF && !s[$0]++')"
  while IFS= read -r p; do
    [ -n "$p" ] && [ -e "$p" ] || continue
    "$DF" -kP "$p" 2>/dev/null | awk -v p="$p" 'NR == 2 {
      m = $0; for (i = 1; i <= 5; i++) sub(/^[^ \t]+[ \t]+/, "", m)
      if ($2 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/) printf "%s\t%.0f\t%.0f\t%s\t%s\n", m, $2 / 1024, $4 / 1024, $5, p }'
  done <<EOF
$paths
EOF
}

# ---- processes --------------------------------------------------------------------------------------
PROC_STATE=ok; PROC_NOTE=""
# snapshot → $TMPD/ps : pid TAB ppid TAB lstart TAB etime TAB cpu TAB rss_kb TAB tty TAB command
take_ps() {
  local src="$TMPD/ps.raw"
  if [ -n "${LOOMWRIGHT_MH_PS_SNAPSHOT:-}" ]; then
    cp "$LOOMWRIGHT_MH_PS_SNAPSHOT" "$src" 2>/dev/null || { PROC_STATE=unavailable; PROC_NOTE="LOOMWRIGHT_MH_PS_SNAPSHOT is unreadable"; return 1; }
  elif [ "${HERMETIC_TEST_ENV:-}" = 1 ]; then
    PROC_STATE=skipped; PROC_NOTE="HERMETIC_TEST_ENV=1 without LOOMWRIGHT_MH_PS_SNAPSHOT"; return 1
  else
    env TZ=UTC0 LC_ALL=C ps -A -ww -o pid=,ppid=,lstart=,etime=,%cpu=,rss=,tty=,command= > "$src" 2>/dev/null \
      || { PROC_STATE=unavailable; PROC_NOTE="ps failed"; return 1; }
  fi
  awk '
    function tok() { if (!match(line, /^[^ \t]+/)) return ""; t = substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1); sub(/^[ \t]+/, "", line); return t }
    { line = $0; sub(/^[ \t]+/, "", line); pid = tok(); ppid = tok()
      if (pid !~ /^[0-9]+$/ || ppid !~ /^[0-9]+$/) next
      if (!match(line, /^[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+/)) next
      ls = substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1); sub(/^[ \t]+/, "", line)
      gsub(/[ \t]+/, " ", ls)
      et = tok(); cpu = tok(); rss = tok(); tty = tok()
      if (et == "" || tty == "") next
      gsub(/\t/, " ", line); sub(/[ \t]+$/, "", line)
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", pid, ppid, ls, et, cpu, rss, tty, line }' "$src" > "$TMPD/ps" 2>/dev/null
  [ -s "$TMPD/ps" ] || { PROC_STATE=unavailable; PROC_NOTE="the process snapshot is empty"; return 1; }
  return 0
}

take_cwd() {
  local d c
  : > "$TMPD/cwd"
  if [ -n "${LOOMWRIGHT_MH_CWD_FILE:-}" ]; then cp "$LOOMWRIGHT_MH_CWD_FILE" "$TMPD/cwd" 2>/dev/null; return 0; fi
  case "$OS" in
    darwin) lsof -a -d cwd -Fpn 2>/dev/null | awk '/^p/ { p = substr($0, 2) } /^n/ { if (p != "") print p "\t" substr($0, 2) }' > "$TMPD/cwd" ;;
    linux)
      for d in "$PROC"/[0-9]*; do
        [ -L "$d/cwd" ] || continue
        c="$(readlink "$d/cwd" 2>/dev/null)" || continue
        c="${c% (deleted)}"
        [ -n "$c" ] && printf '%s\t%s\n' "${d##*/}" "$c" >> "$TMPD/cwd"
      done ;;
  esac
  return 0
}

# the known checkouts (physical paths) and, per checkout, the folders inside which a process is its orphan
known_checkouts() {
  local r src
  src="$ROOTS$(printf '%s' "${LOOMWRIGHT_KNOWN_CHECKOUTS:-}" | tr ':' '\n')"
  [ -n "$(printf '%s' "$src" | tr -d '[:space:]')" ] || src="$(git rev-parse --show-toplevel 2>/dev/null)"
  printf '%s\n' "$src" | while IFS= read -r r; do
    [ -n "$r" ] && [ -d "$r" ] || continue
    (cd "$r" 2>/dev/null && pwd -P)
  done | awk 'NF && !s[$0]++'
}
# areas → $TMPD/areas : `<area path>\t<checkout>` (the checkout, its -lanes folder, its git worktrees)
build_areas() {
  local c w
  : > "$TMPD/areas"
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    printf '%s\t%s\n' "$c" "$c" >> "$TMPD/areas"
    printf '%s\t%s\n' "$c-lanes" "$c" >> "$TMPD/areas"
    git -C "$c" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p' | while IFS= read -r w; do
      [ -n "$w" ] && [ "$w" != "$c" ] && printf '%s\t%s\n' "$w" "$c"
    done >> "$TMPD/areas"
  done < "$TMPD/checkouts"
  return 0
}
# lanes → $TMPD/lanes : `<lane path>\t<run>/<L>` from every known checkout's lane tables
build_lanes() {
  local c t run lane path rest p
  : > "$TMPD/lanes"
  while IFS= read -r c; do
    for t in "$c"/.supervisor/automate/*.lanes; do
      [ -f "$t" ] || continue
      run="$(basename "$t" .lanes)"
      while IFS="$T" read -r lane path rest || [ -n "${lane:-}" ]; do
        case "$lane" in L[0-9]|L[0-9][0-9]) ;; *) continue ;; esac
        [ -n "${path:-}" ] || continue
        p="$(cd "$path" 2>/dev/null && pwd -P)" || p="${path%/}"
        printf '%s\t%s/%s\n' "$p" "$run" "$lane" >> "$TMPD/lanes"
      done < "$t"
    done
  done < "$TMPD/checkouts"
  return 0
}
build_registry() {   # → $TMPD/reg : `<pid>\t<kind>` of every live (not finished) registry entry
  : > "$TMPD/reg"
  if [ -n "${LOOMWRIGHT_MH_REGISTRY_LIST:-}" ]; then cat "$LOOMWRIGHT_MH_REGISTRY_LIST" 2>/dev/null
  elif [ -f "$HERE/proc-registry.sh" ]; then bash "$HERE/proc-registry.sh" list 2>/dev/null </dev/null; fi \
    | awk -F'\t' '!/^#/ && $3 ~ /^[0-9]+$/ && $5 != "finished" { print $3 "\t" $2 }' > "$TMPD/reg"
  return 0
}
build_slots() {   # → $TMPD/slots : one machine-wide CI-slot holder pid per line
  local f
  : > "$TMPD/slots"
  for f in "$MD"/holders/*; do
    [ -f "$f" ] || continue
    is_uint "${f##*/}" && printf '%s\n' "${f##*/}" >> "$TMPD/slots"
  done
  return 0
}

# classify → $TMPD/procs : the ps columns + cwd + owner (one awk pass; the host rule is janitor's)
classify() {
  awk -F'\t' -v reg="$TMPD/reg" -v slots="$TMPD/slots" -v cwdf="$TMPD/cwd" -v lanes="$TMPD/lanes" -v areas="$TMPD/areas" '
    function ishost(cmd,   exe, w, n, b, i, W) {
      if (index(cmd, "bg-pty-host")) return 1
      n = split(cmd, W, " "); exe = W[1]
      for (i = 1; i <= n; i++) {
        b = exe; sub(/.*\//, "", b); if (b == "claude") return 1
        if (substr(exe, 1, 1) != "/") return 0
        w = W[i + 1]; if (w == "" || substr(w, 1, 1) == "/" || substr(w, 1, 1) == "-") return 0
        exe = exe " " w }
      return 0 }
    function under(path, dir) { return path == dir || index(path, dir "/") == 1 }
    FILENAME == reg { R[$1] = $2; next }
    FILENAME == slots { S[$1] = 1; next }
    FILENAME == cwdf { C[$1] = $2; next }
    FILENAME == lanes { nl++; LP[nl] = $1; LO[nl] = $2; next }
    FILENAME == areas { na++; AP[na] = $1; AC[na] = $2; next }
    { n++; P[n] = $1; PP[$1] = $2; ROW[n] = $0; CMD[$1] = $8; TTY[$1] = $7 }
    END {
      # a wrapper a live host session runs under (its chain passes through it) is that session too
      for (k = 1; k <= n; k++) if (ishost(CMD[P[k]])) {
        q = PP[P[k]]; for (h = 0; h < 64 && q != "" && q > 1; h++) { if (!(q in BELOW)) BELOW[q] = P[k]; q = PP[q] } }
      for (k = 1; k <= n; k++) {
        p = P[k]; own = ""; cwd = (p in C) ? C[p] : ""
        q = p; for (h = 0; h < 64 && q != "" && q > 0; h++) { if (q in R) { own = "registered:" R[q]; break }; if (q == 1) break; q = PP[q] }
        if (own == "") { q = p; for (h = 0; h < 64 && q != "" && q > 0; h++) { if (q in S) { own = "ci_slot"; break }; if (q == 1) break; q = PP[q] } }
        if (own == "" && cwd != "") for (i = 1; i <= nl; i++) if (under(cwd, LP[i])) { own = "lane:" LO[i]; break }
        if (own == "") { q = p; for (h = 0; h < 64 && q != "" && q > 1; h++) { if ((q in CMD) && ishost(CMD[q])) { own = "host_session:" q; break }; q = PP[q] } }
        if (own == "" && (p in BELOW)) own = "host_session:" BELOW[p]
        if (own == "" && cwd != "" && (TTY[p] == "??" || TTY[p] == "?" || TTY[p] == "-")) {
          best = ""; for (i = 1; i <= na; i++) if (under(cwd, AP[i]) && length(AP[i]) > length(best)) best = AP[i]
          if (best != "") own = "checkout_orphan:" best }
        if (own == "") own = "other"
        printf "%s\t%s\t%s\n", ROW[k], (cwd == "" ? "-" : cwd), own } }' \
    "$TMPD/reg" "$TMPD/slots" "$TMPD/cwd" "$TMPD/lanes" "$TMPD/areas" "$TMPD/ps" > "$TMPD/procs" 2>/dev/null
}

cmd_hash() {   # the same `<algo>:<hash>` form as proc-registry.sh's _pr_hash
  local h=""
  if command -v shasum >/dev/null 2>&1; then h="$(printf '%s' "$1" | shasum 2>/dev/null | cut -d' ' -f1)"; [ -n "$h" ] && { printf 'sha1:%s' "$h"; return 0; }; fi
  if command -v sha1sum >/dev/null 2>&1; then h="$(printf '%s' "$1" | sha1sum 2>/dev/null | cut -d' ' -f1)"; [ -n "$h" ] && { printf 'sha1:%s' "$h"; return 0; }; fi
  printf 'cksum:%s' "$(printf '%s' "$1" | cksum | tr -s ' ' ':')"
}
etime_s() {
  awk -v e="$1" 'BEGIN { d = 0
    if (index(e, "-")) { split(e, a, "-"); d = a[1]; e = a[2] }
    if (e !~ /^[0-9]+(:[0-9]+)*$/ || d !~ /^[0-9]+$/) exit
    n = split(e, p, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + p[i]
    print d * 86400 + s }'
}
# proc_json <procs line> — one process object (the command cut at 200 chars)
proc_json() {
  local pid ppid ls et cpu rss tty cmd cwd own es
  IFS="$T" read -r pid ppid ls et cpu rss tty cmd cwd own <<<"$1"
  es="$(etime_s "$et")"
  "$JQ" -nc --arg pid "$pid" --arg ppid "$ppid" --arg ls "$ls" --arg et "$et" --arg es "$es" --arg cpu "$cpu" \
    --arg rss "$rss" --arg tty "$tty" --arg cmd "$cmd" --arg cwd "$cwd" --arg own "$own" --arg h "$(cmd_hash "$cmd")" \
    'def num: if test("^[0-9]+(\\.[0-9]+)?$") then (tonumber + 0) else null end;
     {pid: ($pid | tonumber), ppid: ($ppid | tonumber), lstart: $ls, etime: $et, etime_s: ($es | num),
      cpu_pct: ($cpu | num), rss_mb: (($rss | num) as $k | if $k == null then null else (($k / 1024) | floor) end),
      tty: $tty, command: (if ($cmd | length) > 200 then $cmd[0:200] + "..." else $cmd end),
      cwd: (if $cwd == "" or $cwd == "-" then null else $cwd end), cmd_hash: $h, owner: $own}'
}

scan_procs() {
  known_checkouts > "$TMPD/checkouts"
  take_ps || return 1
  take_cwd; build_areas; build_lanes; build_registry; build_slots; classify
  return 0
}

# ---- --owner-of -------------------------------------------------------------------------------------
if [ -n "$OWNER_OF" ]; then
  scan_procs || exit 0
  awk -F'\t' -v p="$OWNER_OF" '$1 == p { print; exit }' "$TMPD/procs" > "$TMPD/one"
  [ -s "$TMPD/one" ] || exit 0
  IFS="$T" read -r _ _ ls _ _ _ _ cmd _ own < "$TMPD/one"
  printf '%s\t%s\t%s\n' "$own" "$ls" "$(cmd_hash "$cmd")"
  exit 0
fi

# ---- the document -----------------------------------------------------------------------------------
read -r L1 L5 L15 <<<"$(read_load)"
ADM="$(bash "$LOAD_CMD" --json 2>/dev/null </dev/null | head -n 1)"
"$JQ" -e 'type == "object"' >/dev/null 2>&1 <<<"$ADM" || ADM=null
ASRC=loomwright_default
[ -z "${LOOMWRIGHT_LOAD_BUSY:-}${LOOMWRIGHT_LOAD_OVERLOADED:-}" ] || ASRC=env
IFS="$T" read -r MTOT MFREE MAVAIL MCOMP MSU MST <<<"$(read_memory)"
read_disks > "$TMPD/disks"
RULE=null
RF="${LOOMWRIGHT_HOLD_RULE_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/loomwright/hold-rule.json}"
if [ -f "$RF" ] && "$JQ" -e 'type == "object"' "$RF" >/dev/null 2>&1; then RULE="$("$JQ" -c . "$RF" 2>/dev/null)"; fi
[ -n "$RULE" ] || RULE=null

PROCS_JSON='{"by_cpu":[],"by_rss":[]}'; ORPH='[]'; SEEN=0
if [ "$PROCS" = 1 ]; then
  if scan_procs; then
    SEEN="$(wc -l < "$TMPD/procs" | tr -d ' ')"
    sort -t "$T" -k5,5 -g -r "$TMPD/procs" | head -n "$TOP" > "$TMPD/top_cpu"
    sort -t "$T" -k6,6 -g -r "$TMPD/procs" | head -n "$TOP" > "$TMPD/top_rss"
    awk -F'\t' '$10 ~ /^checkout_orphan:/' "$TMPD/procs" > "$TMPD/orph"
    for f in top_cpu top_rss orph; do
      : > "$TMPD/$f.json"
      while IFS= read -r line; do [ -n "$line" ] && proc_json "$line" >> "$TMPD/$f.json"; done < "$TMPD/$f"
    done
    PROCS_JSON="$("$JQ" -sc --slurpfile r "$TMPD/top_rss.json" '{by_cpu: ., by_rss: $r}' "$TMPD/top_cpu.json")"
    ORPH="$("$JQ" -sc . "$TMPD/orph.json")"
  fi
else
  PROC_STATE=not_sampled; PROC_NOTE="--no-procs"
  known_checkouts > "$TMPD/checkouts"
fi
CHK="$("$JQ" -Rsc 'split("\n") | map(select(length > 0))' < "$TMPD/checkouts" 2>/dev/null)"; [ -n "$CHK" ] || CHK='[]'

"$JQ" -n -c \
  --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg os "$OS" \
  --arg l1 "$L1" --arg l5 "$L5" --arg l15 "$L15" --argjson adm "$ADM" --arg asrc "$ASRC" \
  --arg tot "$MTOT" --arg fr "$MFREE" --arg av "$MAVAIL" --arg comp "$MCOMP" --arg su "$MSU" --arg st "$MST" \
  --rawfile disks "$TMPD/disks" --arg warn "$WARN_MB" --arg wsrc "$WARN_SRC" --argjson rule "$RULE" \
  --arg ps "$PROC_STATE" --arg pn "$PROC_NOTE" --arg seen "$SEEN" --argjson top "$PROCS_JSON" --argjson orph "$ORPH" \
  --argjson chk "$CHK" '
  def num: if test("^[0-9]+(\\.[0-9]+)?$") then (tonumber + 0) else null end;
  ($warn | tonumber) as $w
  | ([$disks | split("\n")[] | select(length > 0) | split("\t")
      | {mount: .[0], total_mb: (.[1] | num), free_mb: (.[2] | num), used_pct: (.[3] | sub("%$"; "") | num), path: .[4]}]
     | group_by(.mount) | map(.[0] + {paths: map(.path)} | del(.path)
        | . + {warn: (.free_mb != null and .free_mb < $w)})) as $d
  | {schema_version: 1, generated_at: $at, os: $os,
     load: {load1: ($l1 | num), load5: ($l5 | num), load15: ($l15 | num)},
     cpus: ($adm.cpus // null), admission: $adm,
     memory: {pressure: ($adm.mem_pressure // "unknown"), pressure_source: ($adm.mem_source // null),
              total_mb: ($tot | num), free_mb: ($fr | num), available_mb: ($av | num), compressed_mb: ($comp | num),
              swap_used_mb: ($su | num), swap_total_mb: ($st | num)},
     disks: $d,
     thresholds: {admission: {busy_at: ($adm.busy_at // null), overloaded_at: ($adm.overloaded_at // null), source: $asrc},
                  disk_warn_mb: {value: $w, source: $wsrc}, rule: $rule},
     warnings: [$d[] | select(.warn) | "disk_low \(.mount) free=\(.free_mb)MB below \($w)MB"],
     processes: {state: $ps, note: (if $pn == "" then null else $pn end), seen: ($seen | tonumber)},
     top: $top, orphans: $orph, checkouts: $chk}'
exit 0
