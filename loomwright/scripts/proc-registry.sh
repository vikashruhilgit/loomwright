#!/usr/bin/env bash
# proc-registry.sh — the one registry of every detached process the plugin starts, so a stray or
# orphaned one can be listed and stopped safely. This header IS the contract (no other doc restates
# it); launchers code against it, never against the functions below.
#
# SUBCOMMANDS
#   register --pid <p> --kind <k> --purpose <text>
#            [--repo <root>] [--run-id <id>] [--runfile <path>] [--lane <dir>]
#            [--owner-pid <pid>] [--max-lifetime <s>] [--grace <s>] [--stop-hint <text>]
#            [--expect <substring>] [--session-id <id>]
#       Record one live process. Fail-SAFE: ALWAYS exits 0. A failure writes nothing and prints
#       exactly one `proc-registry: register failed — <reason>` line on stderr (bad or missing
#       argument, unknown kind, jq missing, registry dir unavailable or unwritable, dead pid). A
#       launcher calls it fully redirected and never lets it change the launch.
#       --expect: wait, bounded at about 2.5 s, until the command line BOTH contains <substring> AND
#       has exec'd past its launcher — its first word is not `nohup` or `env` (bare or a path such
#       as /usr/bin/env, the `#!/usr/bin/env bash` stage), and it is not the --owner-pid's own
#       command line (a forked child that has not exec'd yet still shows its parent's) — before
#       hashing. Those stages' lines already carry the final arguments, so the substring alone would
#       match (and hash) a line the process is about to replace; this exec wait lives HERE and nowhere
#       else — a launcher never hand-rolls its own. If the condition never holds the entry is still
#       written and one `proc-registry: register — command line never matched --expect` line is
#       printed on stderr.
#       Relative --repo / --runfile / --lane paths are made absolute against the caller's cwd.
#       AUTO-PRUNE: after the entry is written, register runs `prune` (below), silently and fail-safe,
#       at most once per LOOMWRIGHT_PROC_PRUNE_EVERY_MIN minutes (a whole number, default 10; 0 = on
#       every register), throttled by the mtime of <registry dir>/.prune-stamp. Before this the registry
#       was pruned only by `reap --apply` (/janitor or by hand), so it grew by one or two files per
#       launch, and every SessionStart summary paid for each dead entry.
#
# WRAPPER KINDS (lane, phase, drain): the launcher's pid is a wrapper, not the session it runs, so one
# launch writes TWO entries of the same kind (the same cap applies to both; `list` shows two rows, and
# each purpose says which is the wrapper and which the session):
#   the wrapper  registered by its launcher (no --owner-pid). It runs the session in the BACKGROUND,
#                traps TERM/INT/HUP to pass a TERM on to it, and waits while the session is alive
#                before its own teardown (so its EXIT cleanup never runs under a live session);
#   the session  registered by the wrapper right after the background launch — fail-safe, fully
#                redirected and itself in the background, so it never delays the wrapper's wait — with
#                --owner-pid = the wrapper and --expect, so the hash is the exec'd command line. It
#                reads finished once the session exits, and orphaned once the wrapper is gone.
#   reap never derives one pid from another (no ppid / child walk): a KILL, which a wrapper cannot pass
#   on, reaches the session only through the session's OWN entry. `reap --apply` processes entries
#   that carry an owner_pid after the rest, so a session whose wrapper the same pass stopped already
#   reads orphaned and takes the ordinary TERM / KILL path.
#   A wrapper's own teardown (the drain's salvage, worktree removal, lock release and death marker;
#   a lane / phase wrapper's death marker, a TERMed lane wrapper's end of its phase session) runs only AFTER its session exits, so the wrapper entry
#   defaults to the longer WRAPPER grace (see GRACE): a KILL inside that teardown would leave no
#   death marker (and a drain's lock and worktree behind), so a dead session would read as completed.
#   Honest limits: a session that ignores TERM keeps its wrapper waiting, so the wrapper is KILLed
#   after grace_s and its teardown never runs; a teardown slower than the WRAPPER grace (the
#   drain's salvage has no time bound of its own) is KILLed the same way; a session whose own
#   registration failed is reachable only through its wrapper's TERM.
#   list [--scan]
#       One row per entry (TSV after a `# id kind pid age class evidence` header): id, kind, pid,
#       age (the live process's elapsed time, `-` when it is gone), class, and the evidence for that
#       class. Read-only: creates nothing, changes nothing. ALWAYS exits 0; an empty, missing or
#       unavailable registry prints `(no entries)`. `--scan` is the one accepted argument; any other
#       is warned about on stderr and ignored.
#       --scan  after the registry rows, ONE row per process `summary --scan` counts (the very same
#               predicate and exclusions, run once over ONE snapshot that also classifies the registry
#               rows), in the same columns:
#                 unreg-<pid>  unregistered  <pid>  <age>s  unregistered  <rule>; lstart=<lstart>; cmd_hash=<algo>:<hash>
#               <rule> is `plugin script path <the matching command-line word>` or `gone temp python
#               script <path>`; lstart and cmd_hash are the snapshot's, in the form `stop-unregistered`
#               takes. Then ONE comment line: `# scan: <u> unregistered` (u = the row count, equal to
#               summary's <u> on the same snapshot), `# scan: skipped — <why>` (HERMETIC SCAN SKIP) or
#               `# scan: unavailable — <why>` (registry unavailable / unreadable, jq missing, the
#               snapshot failed) — never a guess. `(no entries)` then prints only when no row of
#               either kind printed.
#   summary [--scan]
#       Exactly ONE line on stdout. Read-only: never signals, creates nothing, changes nothing. Exits
#       0; any other argument is a usage error (exit 2). The line is
#         proc-registry: summary — <E> entries: <r> running, <o> overdue, <a> orphaned, <f> finished
#       E counts every entry file, and each is classified by the SAME code `list` uses (CLASSES), fed
#       from ONE process snapshot per call, however many entries exist:
#         env TZ=UTC0 LC_ALL=C ps -A -ww -o pid=,ppid=,lstart=,etime=,command=
#       (the lstart column under the same TZ/locale pin as pid_start; `-A` is the POSIX spelling both
#       BSD and procps accept, equal to BSD `-ax`). No snapshot is taken when there
#       is nothing to classify or scan. An empty or missing registry prints the line with every count
#       0. The line is instead
#         proc-registry: summary — unavailable
#       when the registry is unavailable (REGISTRY LOCATION), its path is unreadable or not a
#       directory, jq is missing, or the snapshot fails or comes back empty — never a guess.
#       --scan  also counts UNREGISTERED processes that look like the plugin's and appends
#               `; <u> unregistered` (u is 0 when the scan is skipped). A process in the same snapshot
#               counts when ALL of these hold:
#                 - its command line contains `/loomwright/scripts/` (a checkout) or
#                   `/loomwright/<one segment>/scripts/` (an installed, versioned plugin root), OR it
#                   is a `python*` command whose script path lies in a temp dir (/tmp, /var/tmp,
#                   /var/folders, their /private forms, or $TMPDIR) and no longer exists;
#                 - it is older than LOOMWRIGHT_PROC_UNREG_MIN_S seconds (a whole number, else the
#                   default 3600);
#                 - it is not the live process of an entry (an entry whose class is not finished: a
#                   recycled pid's new process IS unregistered), nor a descendant of one (its
#                   snapshot ppid chain, at most 64 hops, reaches such a process);
#                 - it is not this call's own process, a direct child of it, or an ancestor ($PPID,
#                   then the snapshot's ppid chain).
#               HERMETIC SCAN SKIP: under HERMETIC_TEST_ENV=1 with LOOMWRIGHT_PROC_PS_SNAPSHOT unset
#               the scan is skipped, so no suite reads the live machine through it (the HERMETIC
#               REDIRECT's counterpart; classification of the hermetic registry still runs). The same
#               skip gates `list --scan` and `stop-unregistered`.
#               Honest limits: the python rule reads the first non-option argument as the script, so a
#               relative path or one containing a space is not checked; a process that rewrites its
#               argv is invisible to the scan; a WANTED long-lived plugin process that neither
#               registers nor descends from a registered one is counted, so each such process
#               registers itself (the wave's lane-sampler.sh does, as kind lane: under --parent-pid owned
#               by its coordinator, orphaned when it dies; under --run-scoped with no owner pid, and it
#               exits by itself once its run's lane table holds no live lane, which finishes the entry).
#       LOOMWRIGHT_PROC_PS_SNAPSHOT=<file> is read IN PLACE of running ps (same columns): a production
#       input (janitor-report.sh passes its one shared ps snapshot, so every section reads one moment)
#       as well as a test seam.
#   reap [--apply] [<id>...]
#       Without --apply (the DEFAULT): a dry run — prints the action it would take per entry, sends
#       no signal, writes nothing. With --apply, per entry (all entries, or only the named ids):
#         overdue / orphaned  re-read the live lstart + command-line hash IMMEDIATELY before the
#                             signal; TERM; wait up to the entry's grace_s while it still matches;
#                             re-check again and send KILL only if it STILL matches; remove the
#                             entry (kept only when the process survives a KILL, or a signal fails).
#         finished            pruned: the file is removed, no signal.
#         running             never touched.
#       Every processed (non-running) entry appends one line to <registry dir>/reap.log; each append
#       keeps that log to its last 1000 lines (nothing else rotates it). An id that is not in the
#       registry is reported and skipped. Entries with an owner_pid are processed last (WRAPPER
#       KINDS). Exits 0; a usage error (unknown option, malformed id)
#       exits 2.
#   prune [--dry-run]
#       Removes ONLY the entries whose process is provably gone: never sends a signal, never touches an
#       overdue, orphaned or running entry, nor a `finished` one whose pid still has its lstart (a
#       changed command line, an unreadable or malformed entry: those wait for `reap`). It reads every
#       entry (BULK PASS), THEN takes ONE snapshot, so an entry written after the snapshot is never
#       read; a live snapshot that lacks this very process is broken and prunes nothing (that check is
#       skipped when LOOMWRIGHT_PROC_PS_SNAPSHOT supplies the snapshot — one taken by another process
#       never holds this one — so a caller passing that file vouches that it is current; no in-tree
#       caller passes one to prune, and the live re-check below still guards each deletion). An entry is a
#       candidate when its pid is not in the snapshot (`pid gone`) or has another lstart there (`lstart
#       differs (pid recycled)`), and each candidate is re-checked LIVE before its file goes: `pid gone`
#       only while `kill -0 <pid>` fails, `lstart differs` only while a live `ps -o lstart=` still
#       differs from the entry's pid_start; one that fails the re-check (the pid answers `kill -0`, or
#       its live lstart is now equal or unreadable) is kept: the re-check did not confirm it gone, which
#       is not proof it is alive. Every pruned entry
#       appends one reap.log line (`… class=finished  pruned (no signal; auto-prune)  <why>`), in ONE
#       append and ONE trim to the last 1000 lines. Prints one `proc-registry: prune — <n> pruned[; <k>
#       kept (not confirmed gone on a live re-check)]` line (`would be pruned` and one `would prune …` row per entry
#       under --dry-run, which writes nothing), or `proc-registry: prune — unavailable[ (<why>)]`.
#       Exits 0; an unknown argument exits 2.
#   stop-unregistered --pid <p> --start <lstart> --hash <cmd_hash> [--apply]
#   stop-unregistered --pid <p> --start <lstart> --hash <cmd_hash> --checkout-orphan <path> [--apply]
#       --checkout-orphan <path> (janitor's checkout-orphans group): condition (2) below is replaced by a LIVE
#       re-read of machine-health.sh --owner-of <pid> --root <path>, which must still say exactly
#       `checkout_orphan:<path>` (cwd inside that checkout, no live host session on the chain, no terminal);
#       (1) and (3) are unchanged, and so is the TERM → wait → re-check → KILL path.
#       The guarded stop for ONE owner-picked unregistered process (a `list --scan` row: --start and
#       --hash are its lstart= / cmd_hash= values). It signals only a pid that, at call time, (1) is
#       not the live process of an entry, (2) is still counted by the --scan predicate (over ONE
#       snapshot — so never a descendant of a live entry, nor this call's own family), and (3) still
#       has that live lstart AND command-line hash, re-read IMMEDIATELY before TERM. Otherwise it
#       prints exactly one `not signalled: <reason>` line (a live registry entry, the predicate fails,
#       pid gone, recycled — lstart or command line differs —, the registry unavailable, the scan
#       skipped or the snapshot failed) and sends no signal. Without --apply (the DEFAULT) it then
#       only prints what it would do. With --apply it takes reap's TERM → wait (the "every other"
#       grace) → re-check → KILL path, the very same code, and appends ONE line to reap.log (a
#       refusal too; creating the registry dir when it is missing; nothing when the registry is
#       unavailable or unreadable). Exits 0; a bad argument (unknown,
#       missing --pid / --start / --hash, a pid that is not a positive integer or is 1, a value with
#       a newline) is a usage error: exit 2.
#   A missing or unknown subcommand is a usage error: exit 2. `help` / `-h` / `--help` exit 0.
#
# BULK PASS (summary, list --scan, prune): every entry file is read in ONE awk + ONE jq call, before the
# snapshot, and joined against the snapshot in ONE awk. An entry whose pid is not in the snapshot, or is
# there with another lstart, is `finished` right there, with the very evidence the per-entry classifier
# gives it (`pid gone` / `lstart differs (pid recycled)`); only the rest (a pid that still has its
# lstart, or an entry the bulk read could not parse) runs the per-entry classifier. So the cost of a
# call grows with the LIVE entries, not with the dead ones: 700 dead entries are a fixed handful of
# forks (SessionStart's `summary --scan` took ~22 s over them at load 77 before; test-proc-registry.sh
# leg_bulk_700 bounds it). `list` without --scan and `reap` take no snapshot and stay per entry.
#
# NEVER SIGNAL BY PID ALONE. Every TERM and every KILL is preceded, in the same pass, by a check that
# the pid's live `lstart` AND the hash of its live command line still equal the entry's; reap takes
# ids, never pids, so a pid that is not in the registry is never touched. A recycled pid (alive, but
# a different start time or command line) is `finished`, and finished entries are only pruned. The
# one pid-taking path, stop-unregistered, requires the caller's recorded lstart + hash and applies
# the same check against them.
# Honest limit: a tiny window remains between the last check and the kill(2) call itself.
#
# ENTRY: <registry dir>/<id>.json, built with `jq --arg` (never shell-templated). Keys:
#   pid             the registered process
#   pid_start       `env TZ=UTC0 LC_ALL=C ps -o lstart= -p <pid>`, whitespace-trimmed
#   cmd_hash        `<algo>:<hash>` of the full `ps -ww -o command=` line (shasum → sha1sum → cksum)
#   kind            phase | lane | drain | postmortem | merge-watch
#   purpose         free text
#   repo, run_id, runfile, lane, owner_pid, owner_start (owner's lstart, read at register time),
#   stop_hint, session_id (--session-id, else the harness session-id env var)
#                   null when absent
#   max_lifetime_s  the lifetime cap in seconds (see CAPS)
#   grace_s         seconds reap waits between TERM and KILL (--grace, else the GRACE table)
#   registered_at   UTC ISO-8601
#   The id is `<pid>-<hash of pid + pid_start>`: registering the same live process twice rewrites ONE
#   entry; a different process that later reuses the pid (a different start time) gets a NEW entry
#   and never overwrites the old one. No value may contain a newline.
#
# CLASSES (evaluated in this precedence; the row prints the first that holds):
#   finished  the pid is gone, OR its lstart differs, OR its live command-line hash differs. A
#             recycled pid is never trusted. (A hash made by a different algorithm differs too: it
#             reads finished and is never signalled.)
#   overdue   running and older than max_lifetime_s (age = the live process's `ps -o etime=`).
#   orphaned  running while its owner is gone: the repo dir is missing, OR the runfile's
#             `## Status:` is `done`, OR the lane dir is missing, OR owner_pid is dead or recycled
#             (its lstart differs from owner_start). A missing runfile alone is NOT an orphan.
#   running   otherwise.
#   An entry both overdue and orphaned prints `overdue` (its evidence names both).
#
# CAPS (max_lifetime_s by --kind; this table lives here and nowhere else — launchers pass --kind,
# never a number):
#   phase        21600   (6h)   override LOOMWRIGHT_PROC_MAX_S_PHASE
#   lane         86400   (24h)  override LOOMWRIGHT_PROC_MAX_S_LANE
#   drain        14400   (4h)   override LOOMWRIGHT_PROC_MAX_S_DRAIN
#   postmortem   3600    (1h)   override LOOMWRIGHT_PROC_MAX_S_POSTMORTEM
#   merge-watch  no default: --max-lifetime is REQUIRED (the watcher owns its cap and passes its own
#                resolved value); without it register takes the fail-safe path.
#   Precedence: --max-lifetime, then the env override (a positive integer; anything else is
#   ignored), then the table.
#
# GRACE (grace_s when --grace is not passed; like CAPS, this table lives here and nowhere else —
# launchers never pass --grace):
#   WRAPPER      120   a phase / lane / drain entry registered WITHOUT --owner-pid (the wrapper of a
#                      WRAPPER KIND): covers its session's TERM exit plus its own teardown (bounded
#                      parts: the webhook's 5 s curl cap, the desktop notifier's 3 s cap; the salvage
#                      and `git worktree remove` are not time-bounded — see WRAPPER KINDS' limits)
#   every other   10   sessions (--owner-pid set), postmortem, merge-watch (its EXIT trap only
#                      removes its marker), and a stop-unregistered target
#   reap waits only until the process stops matching, so the grace is a ceiling, not a delay: a
#   wrapper that tears down in 2 s costs reap 2 s. reap is sequential, so each wrapper whose session
#   ignores TERM (or whose teardown hangs) costs up to the WRAPPER grace before its KILL. A process
#   that still matches is given AT LEAST grace_s (under grace_s + 1: the wait reads a whole-second
#   clock), never less, before its KILL.
#
# REGISTRY LOCATION (resolved per call, in this order):
#   1. $LOOMWRIGHT_PROC_REGISTRY_DIR when non-empty (the test seam);
#   2. HERMETIC REDIRECT — when HERMETIC_TEST_ENV=1 (hermetic-test-env.sh): $HERMETIC_SHIM_DIR/procs.
#      If HERMETIC_SHIM_DIR is empty or not a directory the registry is UNAVAILABLE: register fails
#      safe (`register failed — hermetic registry dir unavailable`), list / reap see no entries,
#      summary prints `unavailable`. It
#      never falls back to $HOME and never to `/procs`;
#   3. ${HOME}/.claude/loomwright/procs (user scope, whatever the host mode). An empty HOME is
#      unavailable, the same way.
#   Known limit: a test that neither sources hermetic-test-env.sh nor sets the override, run
#   standalone, still registers into the real home registry.
#
# EXIT CODES: register 0 always; list 0 always; summary 0 (usage error 2); reap 0 (usage error 2); prune 0 (usage error 2);
# stop-unregistered 0, a refusal too (usage error 2); missing/unknown subcommand 2.
# bash 3.2 / BSD userland and Linux procps; needs jq and ps.

set -uo pipefail

PR_ME="proc-registry"
PR_T="$(printf '\t')"

pr_usage() {
  cat <<'USAGE'
usage: proc-registry.sh register --pid <p> --kind <phase|lane|drain|postmortem|merge-watch> --purpose <text> [options]
       proc-registry.sh list [--scan]
       proc-registry.sh summary [--scan]
       proc-registry.sh reap [--apply] [<id>...]
       proc-registry.sh prune [--dry-run]
       proc-registry.sh stop-unregistered --pid <p> --start <lstart> --hash <cmd_hash> [--apply]
       proc-registry.sh stop-unregistered --pid <p> --start <lstart> --hash <cmd_hash> --checkout-orphan <path> [--apply]
See the header comment of proc-registry.sh for the full contract.
USAGE
}

# ---- primitives -------------------------------------------------------------------------------------

_pr_trim() { sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }

_pr_is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
_pr_is_pos_int() { _pr_is_uint "${1:-}" && [ "$1" -gt 0 ] 2>/dev/null; }

# summary's ONE process snapshot: PR_SNAP holds a TSV row per process (pid, ppid, lstart, etime,
# command); while PR_SNAP_ON=1 the three lookups below read it instead of running ps, so `summary`
# classifies with the very code `list` runs. Only summary, `list --scan` and stop-unregistered set it
# (stop-unregistered turns it off again before its live re-checks); register / reap never do.
PR_SNAP_ON=0
PR_SNAP=""

# _pr_snap_get <pid> <col> — one field of <pid>'s snapshot row (2 ppid, 3 lstart, 4 etime, 5 the
# command, everything after the fourth tab); empty when the pid is not in the snapshot. Never runs ps.
_pr_snap_get() {
  awk -F'\t' -v p="$1" -v c="$2" '
    $1 == p {
      if (c < 5) { print $c } else { s = $0; for (k = 1; k < 5; k++) s = substr(s, index(s, "\t") + 1); print s }
      exit
    }' <<<"$PR_SNAP"
}

# _pr_lstart <pid> — the process start time, TZ- and locale-pinned; empty when the pid is gone.
_pr_lstart() {
  _pr_is_uint "${1:-}" || return 0
  [ "$PR_SNAP_ON" != 1 ] || { _pr_snap_get "$1" 3; return 0; }   # summary: the snapshot's lstart
  env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | _pr_trim
}

# _pr_cmdline <pid> — the full live command line; empty when the pid is gone.
_pr_cmdline() {
  _pr_is_uint "${1:-}" || return 0
  [ "$PR_SNAP_ON" != 1 ] || { _pr_snap_get "$1" 5; return 0; }   # summary: the snapshot's command line
  env LC_ALL=C ps -ww -o command= -p "$1" 2>/dev/null | _pr_trim
}

# _pr_hash <string> — `<algo>:<hash>` (shasum → sha1sum → cksum); empty when no tool works.
_pr_hash() {
  local h=""
  if command -v shasum >/dev/null 2>&1; then
    h="$(printf '%s' "$1" | shasum 2>/dev/null | cut -d' ' -f1)"
    [ -n "$h" ] && { printf 'sha1:%s' "$h"; return 0; }
  fi
  if command -v sha1sum >/dev/null 2>&1; then
    h="$(printf '%s' "$1" | sha1sum 2>/dev/null | cut -d' ' -f1)"
    [ -n "$h" ] && { printf 'sha1:%s' "$h"; return 0; }
  fi
  if command -v cksum >/dev/null 2>&1; then
    h="$(printf '%s' "$1" | cksum 2>/dev/null | cut -d' ' -f1)"
    [ -n "$h" ] && { printf 'cksum:%s' "$h"; return 0; }
  fi
  return 0
}

# _pr_etime_s <pid> — the live process's elapsed seconds (from `ps -o etime=`, [[dd-]hh:]mm:ss).
_pr_etime_s() {
  local e
  if [ "$PR_SNAP_ON" = 1 ]; then
    e="$(_pr_snap_get "$1" 4)"   # summary: the snapshot's etime
  else
    e="$(env LC_ALL=C ps -o etime= -p "$1" 2>/dev/null)"
  fi
  _pr_etime_to_s "$e"
}

# _pr_etime_to_s <etime> — seconds from an etime value ([[dd-]hh:]mm:ss); empty when malformed.
_pr_etime_to_s() {
  local e
  e="$(printf '%s' "${1:-}" | tr -d '[:space:]')"
  case "$e" in ''|*[!0-9:-]*) return 0 ;; esac
  awk -v e="$e" 'BEGIN {
    d = 0; i = index(e, "-")
    if (i) { d = substr(e, 1, i - 1) + 0; e = substr(e, i + 1) }
    n = split(e, a, ":"); s = 0
    for (k = 1; k <= n; k++) s = s * 60 + a[k]
    printf "%d", d * 86400 + s
  }'
}

# _pr_abs <path> — absolute form (relative to the caller's cwd); empty stays empty.
_pr_abs() {
  case "${1:-}" in '') return 0 ;; /*) printf '%s' "$1" ;; *) printf '%s/%s' "$PWD" "$1" ;; esac
}

# _pr_resolve_dir — sets PR_DIR, or returns 1 with PR_DIR_WHY (the registry is unavailable).
_pr_resolve_dir() {
  PR_DIR=""; PR_DIR_WHY=""
  if [ -n "${LOOMWRIGHT_PROC_REGISTRY_DIR:-}" ]; then
    PR_DIR="$LOOMWRIGHT_PROC_REGISTRY_DIR"; return 0
  fi
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ]; then   # >>> hermetic redirect
    { [ -n "${HERMETIC_SHIM_DIR:-}" ] && [ -d "${HERMETIC_SHIM_DIR:-}" ]; } || { PR_DIR_WHY="hermetic registry dir unavailable"; return 1; }
    PR_DIR="$HERMETIC_SHIM_DIR/procs"; return 0
  fi   # <<< hermetic redirect
  if [ -z "${HOME:-}" ]; then
    PR_DIR_WHY="HOME is empty"; return 1
  fi
  PR_DIR="$HOME/.claude/loomwright/procs"
  return 0
}

# _pr_default_cap <kind> — the CAPS table (the header mirrors it; test-proc-registry.sh pins both).
_pr_default_cap() {
  case "$1" in
    phase)      printf '21600' ;;
    lane)       printf '86400' ;;
    drain)      printf '14400' ;;
    postmortem) printf '3600' ;;
    *) return 1 ;;
  esac
}

# _pr_default_grace <kind> <owner_pid> — the GRACE table (the header mirrors it; test-proc-registry.sh
# pins both): a wrapper-kind entry without an owner is a wrapper, everything else the short default.
_pr_default_grace() {
  case "$1:${2:-}" in
    phase:|lane:|drain:) printf '120' ;;
    *) printf '10' ;;
  esac
}

# _pr_matches <pid> <pid_start> <cmd_hash> — 0 only when the live process is STILL the registered
# one; otherwise 1 with PR_WHY naming the first difference.
_pr_matches() {
  local cur
  PR_WHY=""
  cur="$(_pr_lstart "$1")"
  [ -n "$cur" ] || { PR_WHY="pid gone"; return 1; }
  [ "$cur" = "$2" ] || { PR_WHY="lstart differs (pid recycled)"; return 1; }
  [ "$(_pr_hash "$(_pr_cmdline "$1")")" = "$3" ] || { PR_WHY="command line differs (pid recycled)"; return 1; }
  return 0
}

_pr_now_iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# _pr_pre_exec <cmdline> — 0 while the line is still a launcher stage (`nohup …` / `env …`, bare or by
# path) that has not exec'd its target yet; the --expect wait below is the ONE place this is checked.
_pr_pre_exec() { case "${1%% *}" in nohup|*/nohup|env|*/env) return 0 ;; esac; return 1; }

# ---- register ---------------------------------------------------------------------------------------

_pr_reg_fail() { printf '%s: register failed — %s\n' "$PR_ME" "$1" >&2; }

cmd_register() {
  local pid="" kind="" purpose="" repo="" run_id="" runfile="" lane="" owner_pid="" max="" grace=""
  local hint="" expect="" sid="${CLAUDE_CODE_SESSION_ID:-}" opt val
  while [ "$#" -gt 0 ]; do
    opt="$1"
    case "$opt" in
      --pid|--kind|--purpose|--repo|--run-id|--runfile|--lane|--owner-pid|--max-lifetime|--grace|--stop-hint|--expect|--session-id)
        [ "$#" -ge 2 ] || { _pr_reg_fail "missing value for $opt"; return 0; }
        val="$2"; shift 2 ;;
      *) _pr_reg_fail "unknown option '$opt'"; return 0 ;;
    esac
    case "$opt" in
      --pid) pid="$val" ;;               --kind) kind="$val" ;;
      --purpose) purpose="$val" ;;       --repo) repo="$val" ;;
      --run-id) run_id="$val" ;;         --runfile) runfile="$val" ;;
      --lane) lane="$val" ;;             --owner-pid) owner_pid="$val" ;;
      --max-lifetime) max="$val" ;;      --grace) grace="$val" ;;
      --stop-hint) hint="$val" ;;        --expect) expect="$val" ;;
      --session-id) sid="$val" ;;
    esac
  done

  case "$pid" in
    '') _pr_reg_fail "missing --pid"; return 0 ;;
    *[!0-9]*|0*) _pr_reg_fail "--pid must be a positive integer without a leading zero"; return 0 ;;
    1) _pr_reg_fail "pid 1 is never registered"; return 0 ;;
  esac
  case "$kind" in
    phase|lane|drain|postmortem|merge-watch) : ;;
    '') _pr_reg_fail "missing --kind"; return 0 ;;
    *) _pr_reg_fail "unknown --kind '$kind'"; return 0 ;;
  esac
  [ -n "$purpose" ] || { _pr_reg_fail "missing --purpose"; return 0; }
  if [ -n "$owner_pid" ]; then
    case "$owner_pid" in *[!0-9]*|0*) _pr_reg_fail "--owner-pid must be a positive integer"; return 0 ;; esac
  fi
  if [ -n "$grace" ]; then
    _pr_is_uint "$grace" || { _pr_reg_fail "--grace must be a whole number of seconds"; return 0; }
  else
    grace="$(_pr_default_grace "$kind" "$owner_pid")"
  fi
  if [ -n "$max" ]; then
    _pr_is_pos_int "$max" || { _pr_reg_fail "--max-lifetime must be a positive whole number of seconds"; return 0; }
  elif max="$(_pr_default_cap "$kind")"; then
    # the per-kind env override (kind is one of the fixed table names here, so the eval is closed)
    local ov="" ov_name
    ov_name="LOOMWRIGHT_PROC_MAX_S_$(printf '%s' "$kind" | tr 'a-z' 'A-Z')"
    eval "ov=\"\${$ov_name:-}\""
    if _pr_is_pos_int "$ov"; then max="$ov"; fi
  else
    _pr_reg_fail "--kind $kind requires --max-lifetime"; return 0
  fi
  case "$purpose$repo$run_id$runfile$lane$hint$expect$sid" in
    *"
"*) _pr_reg_fail "a value contains a newline"; return 0 ;;
  esac
  command -v jq >/dev/null 2>&1 || { _pr_reg_fail "jq not found"; return 0; }
  _pr_resolve_dir || { _pr_reg_fail "$PR_DIR_WHY"; return 0; }

  local st st2 cmd="" matched=0 i=0 end ocmd=""
  st="$(_pr_lstart "$pid")"
  [ -n "$st" ] || { _pr_reg_fail "pid $pid is not running"; return 0; }
  if [ -n "$expect" ]; then
    # a forked child that has not exec'd yet still shows its parent's line (the owner's, for a session)
    [ -z "$owner_pid" ] || ocmd="$(_pr_cmdline "$owner_pid")"
    end=$(( $(date +%s) + 3 ))
    while :; do
      cmd="$(_pr_cmdline "$pid")"
      case "$cmd" in *"$expect"*) _pr_pre_exec "$cmd" || [ "$cmd" = "$ocmd" ] || { matched=1; break; } ;; esac
      [ -n "$(_pr_lstart "$pid")" ] || break
      i=$((i + 1))
      [ "$i" -lt 25 ] || break
      [ "$(date +%s)" -lt "$end" ] || break
      sleep 0.1
    done
  else
    cmd="$(_pr_cmdline "$pid")"
  fi
  st2="$(_pr_lstart "$pid")"
  [ -n "$st2" ] || { _pr_reg_fail "pid $pid exited during registration"; return 0; }
  [ "$st2" = "$st" ] || { _pr_reg_fail "pid $pid changed during registration"; return 0; }
  [ -n "$cmd" ] || { _pr_reg_fail "cannot read the command line of pid $pid"; return 0; }

  local chash idh id owner_start=""
  chash="$(_pr_hash "$cmd")"
  [ -n "$chash" ] || { _pr_reg_fail "no hash tool (shasum, sha1sum, cksum)"; return 0; }
  idh="$(_pr_hash "$pid $st" | sed 's/^[a-z0-9]*://' | tr -cd 'A-Za-z0-9' | cut -c1-16)"
  [ -n "$idh" ] || { _pr_reg_fail "cannot derive an entry id"; return 0; }
  id="$pid-$idh"
  [ -z "$owner_pid" ] || owner_start="$(_pr_lstart "$owner_pid")"

  local json
  json="$(jq -n \
    --arg pid "$pid" --arg pid_start "$st" --arg cmd_hash "$chash" --arg kind "$kind" \
    --arg purpose "$purpose" --arg repo "$(_pr_abs "$repo")" --arg run_id "$run_id" \
    --arg runfile "$(_pr_abs "$runfile")" --arg lane "$(_pr_abs "$lane")" \
    --arg owner_pid "$owner_pid" --arg owner_start "$owner_start" \
    --argjson max_lifetime_s "$max" --argjson grace_s "$grace" \
    --arg registered_at "$(_pr_now_iso)" --arg session_id "$sid" --arg stop_hint "$hint" \
    'def nn: if . == "" then null else . end;
     { pid: ($pid | tonumber), pid_start: $pid_start, cmd_hash: $cmd_hash, kind: $kind,
       purpose: $purpose, repo: ($repo | nn), run_id: ($run_id | nn), runfile: ($runfile | nn),
       lane: ($lane | nn), owner_pid: (if $owner_pid == "" then null else ($owner_pid | tonumber) end),
       owner_start: ($owner_start | nn), max_lifetime_s: $max_lifetime_s, grace_s: $grace_s,
       registered_at: $registered_at, session_id: ($session_id | nn), stop_hint: ($stop_hint | nn) }' \
    2>/dev/null)" || json=""
  [ -n "$json" ] || { _pr_reg_fail "jq could not build the entry"; return 0; }

  local tmp
  ( umask 077; mkdir -p "$PR_DIR" ) 2>/dev/null || { _pr_reg_fail "cannot create $PR_DIR"; return 0; }
  tmp="$(mktemp "$PR_DIR/.register.XXXXXX" 2>/dev/null)" || tmp=""
  [ -n "$tmp" ] || { _pr_reg_fail "cannot write in $PR_DIR"; return 0; }
  if ! printf '%s\n' "$json" > "$tmp" 2>/dev/null || ! mv -f "$tmp" "$PR_DIR/$id.json" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    _pr_reg_fail "cannot write $PR_DIR/$id.json"; return 0
  fi
  if [ -n "$expect" ] && [ "$matched" -ne 1 ]; then
    printf '%s: register — command line never matched --expect\n' "$PR_ME" >&2
  fi
  _pr_auto_prune   # AUTO-PRUNE: throttled, silent, after the entry is written
  return 0
}

# ---- classification (list + summary + reap) ---------------------------------------------------------

# _pr_entry_files — every entry file, sorted (none when the registry is missing or unavailable).
_pr_entry_files() {
  [ -d "$PR_DIR" ] || return 0
  local f
  for f in "$PR_DIR"/*.json; do
    [ -f "$f" ] && printf '%s\n' "$f"
  done | env LC_ALL=C sort
}

# _pr_classify <file> — sets E_ID E_KIND E_PID E_START E_HASH E_GRACE E_AGE E_CLASS E_EVID.
_pr_classify() {
  local f="$1" rec="" max="" repo="" runfile="" lane="" opid="" ostart="" cur="" st="" orphan="" why=""
  E_ID="$(basename "$f" .json)"; E_KIND="?"; E_PID="?"; E_START=""; E_HASH=""; E_GRACE=10; E_AGE="-"
  rec="$(jq -r '
      [.pid, .pid_start, .cmd_hash, .kind, .max_lifetime_s, .grace_s, .repo, .runfile, .lane,
       .owner_pid, .owner_start]
      | map(if . == null then "" else tostring end)
      | if any(.[]; test("[\n\r\u001f]")) then error("bad value") else join("\u001f") end' \
      "$f" 2>/dev/null)" || rec=""
  if [ -z "$rec" ]; then
    E_CLASS=finished; E_EVID="unreadable entry"; return 0
  fi
  IFS=$'\037' read -r E_PID E_START E_HASH E_KIND max E_GRACE repo runfile lane opid ostart <<<"$rec"
  _pr_is_uint "$E_GRACE" || E_GRACE=10
  if ! _pr_is_uint "$E_PID" || [ -z "$E_START" ] || [ -z "$E_HASH" ]; then
    E_CLASS=finished; E_EVID="entry lacks pid / pid_start / cmd_hash"; return 0
  fi
  if ! _pr_matches "$E_PID" "$E_START" "$E_HASH"; then
    E_CLASS=finished; E_EVID="$PR_WHY"; return 0
  fi
  E_AGE="$(_pr_etime_s "$E_PID")"
  [ -n "$E_AGE" ] || E_AGE="-"

  if [ -n "$repo" ] && [ ! -d "$repo" ]; then orphan="${orphan:+$orphan; }repo dir missing: $repo"; fi
  if [ -n "$runfile" ] && [ -f "$runfile" ]; then
    st="$(awk '/^## Status:/ { sub(/^## Status:[[:space:]]*/, ""); sub(/[[:space:]]+$/, ""); print; exit }' "$runfile" 2>/dev/null)"
    if [ "$st" = done ]; then orphan="${orphan:+$orphan; }run file ## Status: done: $runfile"; fi
  fi
  if [ -n "$lane" ] && [ ! -d "$lane" ]; then orphan="${orphan:+$orphan; }lane dir missing: $lane"; fi
  if [ -n "$opid" ]; then
    cur="$(_pr_lstart "$opid")"
    if [ -z "$cur" ]; then
      orphan="${orphan:+$orphan; }owner pid $opid dead"
    elif [ -n "$ostart" ] && [ "$cur" != "$ostart" ]; then
      orphan="${orphan:+$orphan; }owner pid $opid recycled (lstart differs)"
    fi
  fi

  if _pr_is_uint "$max" && _pr_is_uint "$E_AGE" && [ "$E_AGE" -gt "$max" ]; then
    E_CLASS=overdue; E_EVID="age ${E_AGE}s > cap ${max}s${orphan:+; also orphaned: $orphan}"
  elif [ -n "$orphan" ]; then
    E_CLASS=orphaned; E_EVID="$orphan"
  else
    why="identity matches"
    _pr_is_uint "$max" && why="$why; age ${E_AGE}s <= cap ${max}s"
    E_CLASS=running; E_EVID="$why"
  fi
  return 0
}

# ---- the bulk pass (summary, list --scan, prune; header: BULK PASS) ----------------------------------

# _pr_bulk_read <files> — ONE read of every entry file (awk keeps the file boundaries, then one jq parses
# each file's text, `fromjson?` so a malformed file only yields a row without fields): sets PR_BULK to
# one `<file> US <pid> US <pid_start> US <cmd_hash> US <kind>` row per file it could parse. A file it
# could not read, or one that is empty, has no row; _pr_rows sends it to the per-entry path. Run BEFORE
# the snapshot: every entry it reads was written before that snapshot, so a live process of one is in it.
PR_BULK=""
_pr_bulk_read() {
  PR_BULK=""
  [ -n "$1" ] || return 0
  PR_BULK="$(printf '%s\n' "$1" | tr '\n' '\000' | env LC_ALL=C xargs -0 awk '
      FNR == 1 { if (f != "") print f "\t" b; f = FILENAME; b = "" }
      { b = b $0 " " }
      END { if (f != "") print f "\t" b }' 2>/dev/null \
    | jq -Rr 'index("\t") as $i | .[:$i] as $f | (.[$i + 1:] | try fromjson catch null) as $e
        | [$f] + (if ($e | type) == "object" then [$e.pid, $e.pid_start, $e.cmd_hash, $e.kind] else [] end)
        | map(if . == null then "" else tostring end)
        | if any(.[]; test("[\n\r\t\u001f]")) then [$f] else . end
        | join("\u001f")' 2>/dev/null)" || :
  return 0
}

# _pr_rows <files> — one `<verdict> US <file> US <pid> US <kind> US <why>` row per entry file, in order.
# With the snapshot on and a bulk read, an entry whose pid is not in the snapshot is `finished` / `pid
# gone`, and one whose pid is there with another lstart is `finished` / `lstart differs (pid recycled)`
# — exactly what _pr_classify says of them, with no fork per entry. Every other entry (its pid still
# has its lstart, its fields are missing or malformed, or it has no bulk row) is `check`: the caller runs
# the full _pr_classify on it. Without the snapshot every row is `check`.
_pr_rows() {
  [ -n "$1" ] || return 0
  if [ "$PR_SNAP_ON" != 1 ]; then
    printf '%s\n' "$1" | awk '{ printf "check\037%s\037\037\037\n", $0 }'
    return 0
  fi
  { printf '%s\n' "$PR_SNAP"; printf '\037SNAP\037\n'; printf '%s\n' "$PR_BULK"; printf '\037BULK\037\n'; printf '%s\n' "$1"; } | awk '
    BEGIN { s = 1 }
    $0 == "\037SNAP\037" { s = 2; next }
    $0 == "\037BULK\037" { s = 3; next }
    s == 1 { n = split($0, a, "\t"); if (n >= 3 && !(a[1] in ls)) ls[a[1]] = a[3]; next }
    s == 2 { n = split($0, b, "\037"); if (n == 5) row[b[1]] = $0; next }
    $0 == "" { next }
    {
      f = $0; v = "check"; p = ""; k = ""; w = ""
      if (f in row) {
        split(row[f], b, "\037"); p = b[2]; st = b[3]; h = b[4]; k = b[5]
        if (p ~ /^[1-9][0-9]*$/ && st != "" && h != "") {
          if (!(p in ls)) { v = "finished"; w = "pid gone" }
          else if (ls[p] != st) { v = "finished"; w = "lstart differs (pid recycled)" }
        }
      }
      printf "%s\037%s\037%s\037%s\037%s\n", v, f, p, k, w
    }'
}

# _pr_classify_row <row> — sets the E_* of one _pr_rows row: a `finished` verdict as is, `check` through
# the full _pr_classify (the same E_* it would set).
_pr_classify_row() {
  local v f p k w
  IFS=$'\037' read -r v f p k w <<<"$1"
  if [ "$v" = finished ]; then
    E_ID="$(f="${f##*/}"; printf '%s' "${f%.json}")"; E_KIND="$k"; E_PID="$p"; E_START=""; E_HASH=""
    E_GRACE=10; E_AGE="-"; E_CLASS=finished; E_EVID="$w"
  else
    _pr_classify "$f"
  fi
}

_pr_age_col() { case "$1" in -|'') printf '%s' "-" ;; *) printf '%ss' "$1" ;; esac; }

cmd_list() {
  local scan=0 a rest=""
  for a in "$@"; do
    case "$a" in --scan) scan=1 ;; *) rest="${rest:+$rest }$a" ;; esac
  done
  [ -z "$rest" ] || printf '%s: list takes no arguments (ignored: %s)\n' "$PR_ME" "$rest" >&2
  local files="" f n=0 nu=0 avail=0 note="" pid age rule
  printf '# id\tkind\tpid\tage\tclass\tevidence\n'
  if _pr_resolve_dir && command -v jq >/dev/null 2>&1; then avail=1; fi
  if [ "$avail" = 1 ]; then
    files="$(_pr_entry_files)"
    [ "$scan" != 1 ] || _pr_bulk_read "$files"   # BULK PASS: the entries are read BEFORE the snapshot
  fi
  if [ "$scan" = 1 ]; then
    # the snapshot is taken BEFORE the registry rows, so they and the scan rows are one moment
    _pr_scan_prep || note="$PR_SCAN_NOTE"
  fi
  if [ "$avail" = 1 ]; then
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      _pr_classify_row "$f"
      _pr_note_live
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$E_ID" "$E_KIND" "$E_PID" "$(_pr_age_col "$E_AGE")" "$E_CLASS" "$E_EVID"
      n=$((n + 1))
    done <<<"$(_pr_rows "$files")"
  fi
  if [ "$scan" = 1 ]; then
    if [ -z "$note" ]; then
      while IFS="$PR_T" read -r pid age rule; do
        [ -n "$pid" ] || continue
        printf 'unreg-%s\tunregistered\t%s\t%ss\tunregistered\t%s; lstart=%s; cmd_hash=%s\n' "$pid" "$pid" "$age" "$rule" "$(_pr_snap_get "$pid" 3)" "$(_pr_hash "$(_pr_snap_get "$pid" 5)")"
        nu=$((nu + 1))
      done <<<"$(_pr_unreg_rows "$PR_LIVE")"
      note="$nu unregistered"
    fi
    printf '# scan: %s\n' "$note"
  fi
  [ "$((n + nu))" -gt 0 ] || printf '(no entries)\n'
  return 0
}

# ---- summary ----------------------------------------------------------------------------------------

_pr_sum_unavail() { printf 'proc-registry: summary — unavailable\n'; }

# _pr_snapshot — take the ONE snapshot (or read LOOMWRIGHT_PROC_PS_SNAPSHOT in its place) into PR_SNAP
# and turn the lookups over to it; 1 when it fails or holds no row. The lstart field keeps its exact
# text (the day of month is space-padded), so it compares byte-for-byte with a stored pid_start.
_pr_snapshot() {
  local raw=""
  if [ -n "${LOOMWRIGHT_PROC_PS_SNAPSHOT:-}" ]; then
    { [ -f "$LOOMWRIGHT_PROC_PS_SNAPSHOT" ] && [ -r "$LOOMWRIGHT_PROC_PS_SNAPSHOT" ]; } || return 1
    raw="$(cat "$LOOMWRIGHT_PROC_PS_SNAPSHOT" 2>/dev/null)" || return 1
  else
    raw="$(env TZ=UTC0 LC_ALL=C ps -A -ww -o pid=,ppid=,lstart=,etime=,command= 2>/dev/null)" || return 1
  fi
  PR_SNAP="$(printf '%s\n' "$raw" | awk '
    function tok() { if (!match(line, /^[^ \t]+/)) return ""; t = substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1); sub(/^[ \t]+/, "", line); return t }
    {
      line = $0; sub(/^[ \t]+/, "", line)
      pid = tok(); ppid = tok()
      if (pid !~ /^[0-9]+$/ || ppid !~ /^[0-9]+$/) next
      if (!match(line, /^[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+[ \t]+[^ \t]+/)) next
      ls = substr(line, 1, RLENGTH); line = substr(line, RLENGTH + 1); sub(/^[ \t]+/, "", line)
      et = tok()
      if (et == "") next
      sub(/[ \t]+$/, "", line)
      printf "%s\t%s\t%s\t%s\t%s\n", pid, ppid, ls, et, line
    }')"
  [ -n "$PR_SNAP" ] || return 1
  PR_SNAP_ON=1
  return 0
}

# _pr_in_tmp <path> — 0 when <path> lies in a temp dir.
_pr_in_tmp() {
  local t="${TMPDIR:-}"
  case "$1" in /tmp/*|/var/tmp/*|/var/folders/*|/private/tmp/*|/private/var/tmp/*|/private/var/folders/*) return 0 ;; esac
  t="${t%/}"
  [ -n "$t" ] || return 1
  case "$1" in "$t"/*) return 0 ;; esac
  return 1
}

# _pr_live_ancestor <pid> <" live entry pids "> — 0 when <pid>'s snapshot ppid chain (bounded at 64 hops,
# stopping at pid 1) reaches a live entry's pid.
_pr_live_ancestor() {
  local p k=0
  p="$(_pr_snap_get "$1" 2)"
  while _pr_is_uint "$p" && [ "$p" -gt 1 ] && [ "$k" -lt 64 ]; do
    case "$2" in *" $p "*) return 0 ;; esac
    p="$(_pr_snap_get "$p" 2)"; k=$((k + 1))
  done
  return 1
}

# _pr_unreg_rows <" live entry pids "> — the --scan predicate over PR_SNAP (header: summary --scan), the
# ONE implementation: one `<pid> TAB <age s> TAB <rule>` row per look-alike it counts. summary --scan
# counts the rows, `list --scan` prints them, stop-unregistered looks its pid up in them.
_pr_unreg_rows() {
  local ex="$1" live="$1" min p k=0 cands pid et path tok age
  min="${LOOMWRIGHT_PROC_UNREG_MIN_S:-}"
  _pr_is_uint "$min" || min=3600
  ex="$ex$$ "
  p="${PPID:-}"
  while _pr_is_uint "$p" && [ "$p" -gt 1 ] && [ "$k" -lt 64 ]; do   # the caller's ancestors
    ex="$ex$p "
    p="$(_pr_snap_get "$p" 2)"; k=$((k + 1))
  done
  # one row per look-alike that is not excluded: pid, etime, the python script path (`-` otherwise),
  # and the command-line word the rule matched
  cands="$(printf '%s\n' "$PR_SNAP" | awk -F'\t' -v ex="$ex" -v self="$$" '
    index(ex, " " $1 " ") || $2 == self { next }
    { cmd = $0; for (k = 1; k < 5; k++) cmd = substr(cmd, index(cmd, "\t") + 1) }
    match(cmd, /[^ \t]*\/loomwright\/([^\/ \t]+\/)?scripts\/[^ \t]*/) { print $1 "\t" $4 "\t-\t" substr(cmd, RSTART, RLENGTH); next }
    {
      n = split(cmd, w, /[ \t]+/); b = w[1]; sub(/.*\//, "", b)
      if (b !~ /^[Pp]ython/) next
      for (k = 2; k <= n; k++) {
        if (w[k] == "-m" || w[k] == "-c") next
        if (w[k] ~ /^-/) continue
        print $1 "\t" $4 "\t" w[k] "\t" w[k]
        next
      }
    }')"
  while IFS="$PR_T" read -r pid et path tok; do
    [ -n "$pid" ] || continue
    age="$(_pr_etime_to_s "$et")"
    _pr_is_uint "$age" || continue
    [ "$age" -gt "$min" ] || continue
    if [ "$path" != "-" ]; then
      { _pr_in_tmp "$path" && [ ! -e "$path" ]; } || continue
    fi
    ! _pr_live_ancestor "$pid" "$live" || continue   # a descendant of a live entry's process
    if [ "$path" = "-" ]; then
      printf '%s\t%s\tplugin script path %s\n' "$pid" "$age" "$tok"
    else
      printf '%s\t%s\tgone temp python script %s\n' "$pid" "$age" "$path"
    fi
  done <<<"$cands"
  return 0
}

# _pr_note_live — add the entry just classified (E_*) to PR_LIVE unless it is finished: the ONE place
# the live-entry set is built (summary --scan, list --scan, stop-unregistered). A recycled pid's entry is
# finished, so its new process is NOT excluded.
PR_LIVE=" "
_pr_note_live() { [ "$E_CLASS" = finished ] || PR_LIVE="$PR_LIVE$E_PID "; }   # a registered pid is never counted unregistered

# _pr_scan_ok — 1 under the HERMETIC SCAN SKIP (header: summary --scan), which gates every scan.
_pr_scan_ok() {
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ] && [ -z "${LOOMWRIGHT_PROC_PS_SNAPSHOT:-}" ]; then   # >>> hermetic scan skip
    return 1
  fi   # <<< hermetic scan skip
  return 0
}

# _pr_dir_unusable — 0 when PR_DIR exists but cannot be listed (not a directory, unreadable, unsearchable):
# its live entries would be invisible, so a scan over it would call them unregistered.
_pr_dir_unusable() {
  [ -e "$PR_DIR" ] && { [ ! -d "$PR_DIR" ] || [ ! -r "$PR_DIR" ] || [ ! -x "$PR_DIR" ]; }
}

# _pr_scan_prep — the scan's preconditions for `list --scan` and stop-unregistered, in order: the registry
# resolvable, jq present, the registry usable, the HERMETIC SCAN SKIP, then the ONE snapshot (which turns
# the lookups over to it). 1 with PR_SCAN_NOTE = `skipped — <why>` / `unavailable — <why>` otherwise.
_pr_scan_prep() {
  PR_SCAN_NOTE=""
  if ! _pr_resolve_dir; then PR_SCAN_NOTE="unavailable — registry unavailable ($PR_DIR_WHY)"
  elif ! command -v jq >/dev/null 2>&1; then PR_SCAN_NOTE="unavailable — jq not found"
  elif _pr_dir_unusable; then PR_SCAN_NOTE="unavailable — registry $PR_DIR is unreadable or not a directory"
  elif ! _pr_scan_ok; then PR_SCAN_NOTE="skipped — HERMETIC_TEST_ENV=1 without LOOMWRIGHT_PROC_PS_SNAPSHOT"
  elif ! _pr_snapshot; then PR_SCAN_NOTE="unavailable — the process snapshot failed or is empty"
  fi
  [ -z "$PR_SCAN_NOTE" ]
}

cmd_summary() {
  local scan=0 arg
  while [ "$#" -gt 0 ]; do
    arg="$1"; shift
    case "$arg" in
      --scan) scan=1 ;;
      -h|--help) pr_usage; return 0 ;;
      *) printf '%s: summary — unknown argument %s\n' "$PR_ME" "$arg" >&2; pr_usage >&2; return 2 ;;
    esac
  done
  if ! _pr_resolve_dir || ! command -v jq >/dev/null 2>&1; then _pr_sum_unavail; return 0; fi
  if _pr_dir_unusable; then _pr_sum_unavail; return 0; fi
  local files f n=0 nr=0 no=0 na=0 nf=0 do_scan="$scan" u=0 line
  files="$(_pr_entry_files)"
  _pr_bulk_read "$files"   # BULK PASS: the entries are read BEFORE the snapshot
  [ "$scan" != 1 ] || _pr_scan_ok || do_scan=0
  if [ -n "$files" ] || [ "$do_scan" = 1 ]; then
    _pr_snapshot || { _pr_sum_unavail; return 0; }
  fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    _pr_classify_row "$f"
    n=$((n + 1))
    case "$E_CLASS" in
      running) nr=$((nr + 1)) ;;
      overdue) no=$((no + 1)) ;;
      orphaned) na=$((na + 1)) ;;
      *) nf=$((nf + 1)) ;;
    esac
    _pr_note_live
  done <<<"$(_pr_rows "$files")"
  line="proc-registry: summary — $n entries: $nr running, $no overdue, $na orphaned, $nf finished"
  if [ "$scan" = 1 ]; then
    [ "$do_scan" != 1 ] || u="$(_pr_unreg_rows "$PR_LIVE" | awk 'NF { u++ } END { print u + 0 }')"
    line="$line; $u unregistered"
  fi
  printf '%s\n' "$line"
  return 0
}

# ---- reap -------------------------------------------------------------------------------------------

# _pr_log <line> — append to reap.log, then keep only its last 1000 lines.
_pr_log() {
  local log="$PR_DIR/reap.log" tmp
  printf '%s\t%s\n' "$(_pr_now_iso)" "$1" >> "$log" 2>/dev/null || return 0
  tmp="$(mktemp "$PR_DIR/.reap-log.XXXXXX" 2>/dev/null)" || return 0
  if tail -n 1000 "$log" > "$tmp" 2>/dev/null; then mv -f "$tmp" "$log" 2>/dev/null || rm -f "$tmp"; else rm -f "$tmp"; fi
  return 0
}

# _pr_wait_unmatched <pid> <pid_start> <cmd_hash> <seconds> — poll (0.1 s) while the process still
# matches, for AT LEAST <seconds> (and under <seconds> + 1). The clock is whole seconds (bash 3.2 has no
# sub-second clock), so the deadline is one second past `now + <seconds>`: with `now + <seconds>` alone a
# 1 s grace started late in a second lasted as little as ~0.05 s, and a process still handling its TERM
# was KILLed (test-proc-registry.sh AC6 "no longer matches after TERM", red on PR #1159's suite 3).
_pr_wait_unmatched() {
  local end=$(( $(date +%s) + $4 + 1 ))
  while _pr_matches "$1" "$2" "$3"; do
    [ "$(date +%s)" -lt "$end" ] || return 0
    sleep 0.1
  done
  return 0
}

# _pr_term_kill <pid> <pid_start> <cmd_hash> <grace_s> — the ONE TERM → wait → re-check → KILL sequence
# (reap's overdue/orphaned path and stop-unregistered; each caller has re-checked identity immediately
# before calling). Sets PR_OUTCOME, and PR_KEEP=1 when the process may still run (a signal failed, or it
# survived the KILL).
_pr_term_kill() {
  local nokill=""
  PR_OUTCOME=""; PR_KEEP=0
  if ! kill -TERM "$1" 2>/dev/null; then
    PR_OUTCOME="TERM failed"; PR_KEEP=1; return 0
  fi
  _pr_wait_unmatched "$1" "$2" "$3" "$4"
  if [ -n "$(_pr_lstart "$1")" ]; then
    _pr_matches "$1" "$2" "$3" || nokill="$PR_WHY"
    if [ -n "$nokill" ]; then
      PR_OUTCOME="stopped (TERM); no KILL: no longer matches ($nokill)"
    elif ! kill -KILL "$1" 2>/dev/null; then
      PR_OUTCOME="TERM ignored; KILL failed"; PR_KEEP=1
    else
      _pr_wait_unmatched "$1" "$2" "$3" 2
      if _pr_matches "$1" "$2" "$3"; then
        PR_OUTCOME="survived KILL"; PR_KEEP=1
      else
        PR_OUTCOME="stopped (TERM+KILL)"
      fi
    fi
  else
    PR_OUTCOME="stopped (TERM)"
  fi
  return 0
}

# _pr_stop <file> — the overdue/orphaned path of `reap --apply`. Prints the outcome; logs one line.
_pr_stop() {
  local f="$1" what="$E_ID${PR_T}$E_KIND${PR_T}pid=$E_PID${PR_T}class=$E_CLASS" outcome="" keep=0
  if ! _pr_matches "$E_PID" "$E_START" "$E_HASH"; then
    outcome="not signalled: no longer matches ($PR_WHY); pruned"
  else
    _pr_term_kill "$E_PID" "$E_START" "$E_HASH" "$E_GRACE"
    outcome="$PR_OUTCOME"; keep="$PR_KEEP"
    [ "$keep" -ne 1 ] || outcome="$outcome; entry kept"
  fi
  [ "$keep" -eq 1 ] || rm -f "$f" 2>/dev/null
  _pr_log "$what${PR_T}$outcome${PR_T}$E_EVID"
  printf '%s %s (%s, pid %s): %s\n' "$E_CLASS" "$E_ID" "$E_KIND" "$E_PID" "$outcome"
  return 0
}

# _pr_owned_last — the entry files on stdin, those without an owner_pid first (order otherwise kept), so
# a session whose wrapper this pass stops is classified after that stop (header: WRAPPER KINDS).
_pr_owned_last() {
  local f owned=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ "$(jq -r '.owner_pid // empty' "$f" 2>/dev/null)" = "" ]; then printf '%s\n' "$f"; else owned="$owned$f
"; fi
  done
  printf '%s' "$owned"
}

# _pr_dry_row — what `reap` WOULD do with the classified entry (E_*); prints only.
_pr_dry_row() {
  case "$E_CLASS" in
    overdue|orphaned) printf 'would stop %s (%s, pid %s, %s): TERM, KILL after %ss if it still matches — %s\n' "$E_ID" "$E_KIND" "$E_PID" "$E_CLASS" "$E_GRACE" "$E_EVID" ;;
    finished) printf 'would prune %s (%s, pid %s, finished): no signal — %s\n' "$E_ID" "$E_KIND" "$E_PID" "$E_EVID" ;;
    *) printf 'keep %s (%s, pid %s, running)\n' "$E_ID" "$E_KIND" "$E_PID" ;;
  esac
}

cmd_reap() {
  local apply=0 ids="" a f files="" id
  while [ "$#" -gt 0 ]; do
    a="$1"; shift
    case "$a" in
      --apply) apply=1 ;;
      -h|--help) pr_usage; return 0 ;;
      -*) printf '%s: reap — unknown option %s\n' "$PR_ME" "$a" >&2; pr_usage >&2; return 2 ;;
      *)
        case "$a" in
          *[!A-Za-z0-9-]*|-*|'') printf '%s: reap — malformed id %s\n' "$PR_ME" "$a" >&2; return 2 ;;
        esac
        ids="$ids $a" ;;
    esac
  done
  if ! _pr_resolve_dir || ! command -v jq >/dev/null 2>&1; then
    printf '(no entries)\n'; return 0
  fi
  if [ -n "$ids" ]; then
    files=""
    for id in $ids; do
      if [ -f "$PR_DIR/$id.json" ]; then files="$files$PR_DIR/$id.json
"
      else printf '%s: reap — no entry %s (skipped)\n' "$PR_ME" "$id" >&2; fi
    done
  else
    files="$(_pr_entry_files)"
  fi
  files="$(printf '%s\n' "$files" | _pr_owned_last)"
  local n=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1))
    _pr_classify "$f"
    [ "$apply" -eq 1 ] || { _pr_dry_row; continue; }   # the dry-run gate: nothing below runs without --apply
    case "$E_CLASS" in
      overdue|orphaned) _pr_stop "$f" ;;
      finished)
        rm -f "$f" 2>/dev/null
        _pr_log "$E_ID${PR_T}$E_KIND${PR_T}pid=$E_PID${PR_T}class=finished${PR_T}pruned (no signal)${PR_T}$E_EVID"
        printf 'finished %s (%s, pid %s): pruned (no signal) — %s\n' "$E_ID" "$E_KIND" "$E_PID" "$E_EVID" ;;
      *) printf 'keep %s (%s, pid %s, running)\n' "$E_ID" "$E_KIND" "$E_PID" ;;
    esac
  done <<<"$files"
  [ "$n" -gt 0 ] || printf '(no entries)\n'
  [ "$apply" -eq 1 ] || printf '(dry run — nothing signalled or changed; re-run with --apply)\n'
  return 0
}

# ---- prune ------------------------------------------------------------------------------------------

# _pr_log_many — append every line on stdin to reap.log (each stamped like _pr_log), then trim it to its
# last 1000 lines ONCE, however many lines came in.
_pr_log_many() {
  local log="$PR_DIR/reap.log" tmp now
  now="$(_pr_now_iso)"
  awk -v t="$now" 'NF { printf "%s\t%s\n", t, $0 }' >> "$log" 2>/dev/null || return 0
  tmp="$(mktemp "$PR_DIR/.reap-log.XXXXXX" 2>/dev/null)" || return 0
  if tail -n 1000 "$log" > "$tmp" 2>/dev/null; then mv -f "$tmp" "$log" 2>/dev/null || rm -f "$tmp"; else rm -f "$tmp"; fi
  return 0
}

cmd_prune() {
  local dry=0 a files rows row v f p k w id n=0 kept=0 logs="" gone="" st cur
  while [ "$#" -gt 0 ]; do
    a="$1"; shift
    case "$a" in
      --dry-run) dry=1 ;;
      -h|--help) pr_usage; return 0 ;;
      *) printf '%s: prune — unknown argument %s\n' "$PR_ME" "$a" >&2; pr_usage >&2; return 2 ;;
    esac
  done
  if ! _pr_resolve_dir || ! command -v jq >/dev/null 2>&1 || _pr_dir_unusable; then
    printf 'proc-registry: prune — unavailable\n'; return 0
  fi
  files="$(_pr_entry_files)"
  [ -n "$files" ] || { printf 'proc-registry: prune — 0 pruned\n'; return 0; }
  # 1. read every entry, THEN take the snapshot (an entry written after it was not read, so cannot be pruned)
  _pr_bulk_read "$files"
  _pr_snapshot || { printf 'proc-registry: prune — unavailable (the process snapshot failed)\n'; return 0; }
  # a live ps snapshot always holds this very process; one that does not is broken, so nothing is pruned
  if [ -z "${LOOMWRIGHT_PROC_PS_SNAPSHOT:-}" ] && [ -z "$(_pr_snap_get "$$" 3)" ]; then
    printf 'proc-registry: prune — unavailable (the process snapshot lacks this process)\n'; return 0
  fi
  # 2. only the bulk verdicts `pid gone` / `lstart differs`, each re-checked LIVE before its file goes
  rows="$(_pr_rows "$files")"
  PR_SNAP_ON=0
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\037' read -r v f p k w <<<"$row"
    [ "$v" = finished ] || continue
    id="${f##*/}"; id="${id%.json}"
    case "$w" in
      "pid gone")
        if kill -0 "$p" 2>/dev/null; then kept=$((kept + 1)); continue; fi ;;   # alive after all: keep
      "lstart differs (pid recycled)")
        st="$(jq -r '.pid_start // empty' "$f" 2>/dev/null)"; cur="$(_pr_lstart "$p")"
        { [ -n "$st" ] && [ -n "$cur" ] && [ "$cur" != "$st" ]; } || { kept=$((kept + 1)); continue; } ;;
      *) continue ;;
    esac
    n=$((n + 1))
    if [ "$dry" = 1 ]; then
      printf 'would prune %s (%s, pid %s, finished): no signal — %s\n' "$id" "$k" "$p" "$w"
      continue
    fi
    gone="$gone$f
"
    logs="$logs$id${PR_T}$k${PR_T}pid=$p${PR_T}class=finished${PR_T}pruned (no signal; auto-prune)${PR_T}$w
"
  done <<<"$rows"
  # 3. ONE rm for every pruned file, then ONE reap.log append + trim
  [ -z "$gone" ] || printf '%s' "$gone" | tr '\n' '\000' | xargs -0 rm -f 2>/dev/null
  [ "$dry" = 1 ] || [ -z "$logs" ] || printf '%s' "$logs" | _pr_log_many
  printf 'proc-registry: prune — %s %s%s\n' "$n" "$([ "$dry" = 1 ] && echo 'would be pruned' || echo pruned)" "$([ "$kept" -gt 0 ] && printf '; %s kept (not confirmed gone on a live re-check)' "$kept")"
  return 0
}

# _pr_auto_prune — register's AUTO-PRUNE: `prune`, at most once per LOOMWRIGHT_PROC_PRUNE_EVERY_MIN
# minutes (a whole number, default 10; 0 = on every register), throttled by the mtime of
# <registry dir>/.prune-stamp. Silent and fail-safe: register's own outcome never depends on it.
_pr_auto_prune() {
  local every="${LOOMWRIGHT_PROC_PRUNE_EVERY_MIN:-}" stamp="$PR_DIR/.prune-stamp"
  _pr_is_uint "$every" || every=10
  if [ "$every" -gt 0 ] && [ -f "$stamp" ] && [ -n "$(find "$stamp" -mmin "-$every" 2>/dev/null)" ]; then
    return 0
  fi
  : > "$stamp" 2>/dev/null || return 0
  ( cmd_prune ) >/dev/null 2>&1 </dev/null
  return 0
}

# ---- stop-unregistered ------------------------------------------------------------------------------

_pr_su_usage() { printf '%s: stop-unregistered — %s\n' "$PR_ME" "$1" >&2; pr_usage >&2; }

# _pr_su_counted <pid> — 0 when the --scan predicate (over PR_SNAP, live set PR_LIVE) counts <pid>.
_pr_su_orphan() {   # <pid> <checkout> — 0 while machine-health still owns the pid as that checkout's orphan
  # LOOMWRIGHT_PROC_MACHINE_HEALTH names another machine-health.sh (tests)
  local ow
  ow="$(bash "${LOOMWRIGHT_PROC_MACHINE_HEALTH:-$(dirname "${BASH_SOURCE[0]}")/machine-health.sh}" --owner-of "$1" --root "$2" 2>/dev/null </dev/null | head -n 1 | cut -f1)"
  [ "$ow" = "checkout_orphan:$2" ] && return 0
  PR_WHY="pid $1 is no longer a checkout orphan of $2 (machine-health: ${ow:-not running})"; return 1
}
_pr_su_counted() { _pr_unreg_rows "$PR_LIVE" | awk -F'\t' -v p="$1" '$1 == p { f = 1 } END { exit !f }'; }

cmd_stop_unreg() {
  local apply=0 pid="" start="" hash="" orphan="" a files f why="" id grace out
  while [ "$#" -gt 0 ]; do
    a="$1"; shift
    case "$a" in
      --apply) apply=1 ;;
      --pid|--start|--hash|--checkout-orphan)
        [ "$#" -ge 1 ] || { _pr_su_usage "missing value for $a"; return 2; }
        case "$a" in --pid) pid="$1" ;; --start) start="$1" ;; --hash) hash="$1" ;; *) orphan="$1"; [ -n "$orphan" ] || { _pr_su_usage "--checkout-orphan needs a path"; return 2; } ;; esac
        shift ;;
      -h|--help) pr_usage; return 0 ;;
      *) _pr_su_usage "unknown argument $a"; return 2 ;;
    esac
  done
  case "$pid" in
    '') _pr_su_usage "missing --pid"; return 2 ;;
    *[!0-9]*|0*|1) _pr_su_usage "--pid must be a positive integer other than 1, without a leading zero"; return 2 ;;
  esac
  [ -n "$start" ] || { _pr_su_usage "missing --start"; return 2; }
  [ -n "$hash" ] || { _pr_su_usage "missing --hash"; return 2; }
  case "$start$hash" in *"
"*) _pr_su_usage "a value contains a newline"; return 2 ;; esac
  id="unreg-$pid"
  grace="$(_pr_default_grace unregistered "")"

  # 1. the preconditions and the ONE snapshot; 2. the live-entry set from it
  _pr_scan_prep || why="$PR_SCAN_NOTE"
  if [ -z "$why" ]; then
    files="$(_pr_entry_files)"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      _pr_classify "$f"; _pr_note_live
    done <<<"$files"
  fi
  # 3. the refusals, in order (each on its own line: a pid that is a live entry, gone, or not counted)
  [ -n "$why" ] || case "$PR_LIVE" in *" $pid "*) why="pid $pid is the live process of a registry entry" ;; esac
  [ -n "$why" ] || [ -n "$(_pr_snap_get "$pid" 3)" ] || why="pid gone"
  [ -n "$why" ] || [ -n "$orphan" ] || _pr_su_counted "$pid" || why="pid $pid fails the scan predicate (not a plugin look-alike, too young, a descendant of a live entry, or this call's own family)"
  # --checkout-orphan: the janitor row's own predicate, re-read live (machine-health.sh --owner-of)
  [ -n "$why" ] || [ -z "$orphan" ] || _pr_su_orphan "$pid" "$orphan" || why="$PR_WHY"
  # 4. from here on every read is LIVE, never the snapshot: the identity re-check immediately before TERM
  PR_SNAP_ON=0
  [ -n "$why" ] || _pr_matches "$pid" "$start" "$hash" || why="no longer matches ($PR_WHY)"

  if [ -n "$why" ]; then
    out="not signalled: $why"
  elif [ "$apply" -ne 1 ]; then
    printf 'would stop %s (pid %s, unregistered): TERM, KILL after %ss if it still matches\n' "$id" "$pid" "$grace"
    printf '(dry run — nothing signalled or changed; re-run with --apply)\n'
    return 0
  else
    _pr_term_kill "$pid" "$start" "$hash" "$grace"
    out="unregistered $id (pid $pid): $PR_OUTCOME"
  fi
  printf '%s\n' "$out"
  if [ "$apply" -eq 1 ] && [ -n "${PR_DIR:-}" ] && ! _pr_dir_unusable && ( umask 077; mkdir -p "$PR_DIR" ) 2>/dev/null; then
    _pr_log "$id${PR_T}unregistered${PR_T}pid=$pid${PR_T}class=unregistered${PR_T}$out${PR_T}lstart=$start; cmd_hash=$hash"
  fi
  return 0
}

# ---- dispatch ---------------------------------------------------------------------------------------

sub="${1:-}"
[ "$#" -gt 0 ] && shift
case "$sub" in
  register) cmd_register "$@"; exit 0 ;;
  list) cmd_list "$@"; exit 0 ;;
  summary) cmd_summary "$@"; exit $? ;;
  reap) cmd_reap "$@"; exit $? ;;
  prune) cmd_prune "$@"; exit $? ;;
  stop-unregistered) cmd_stop_unreg "$@"; exit $? ;;
  help|-h|--help) pr_usage; exit 0 ;;
  '') printf '%s: missing subcommand\n' "$PR_ME" >&2; pr_usage >&2; exit 2 ;;
  *) printf '%s: unknown subcommand %s\n' "$PR_ME" "$sub" >&2; pr_usage >&2; exit 2 ;;
esac
