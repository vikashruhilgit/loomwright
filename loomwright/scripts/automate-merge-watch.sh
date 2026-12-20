#!/usr/bin/env bash
# automate-merge-watch.sh — the `/automate` merge watcher. PROTOCOL AUTHORITY:
# `skills/automate-loop/SKILL.md` §6 "Post-merge close-out" (armed at §9's
# `awaiting_merge` park AND at its `escalated` park — both modes, the SAME
# launch line below — after the park state is written and before the lock
# release; neither park runs trail-pr — closeout's own trail commits the item
# once its PR has merged).
#
# Usage: automate-merge-watch.sh <runfile> <item> <pr_url> [--cleanup auto|ask]
#        (--cleanup: passed to closeout-settle — default ask, any other value is ask; nothing here
#        sets auto, the setting's source is the caller's)
#        automate-merge-watch.sh --stop <runfile> <pr_url>   (closeout step 7c; see --stop below)
#        automate-merge-watch.sh --stale-check <pid> <pr_url> (read-only: `stale <old> <new>` | `current` |
#                                                              `unknown — <reason>`; the driver's resume check)
#
# Pure bash, no Claude session, no tokens. The launcher detaches it:
#   env -u CLAUDE_PID -u CLAUDECODE nohup bash automate-merge-watch.sh \
#     <runfile> <item> <pr_url> </dev/null >"<runfile dir>/<run_id>.merge-watch.log" 2>&1 &
# (NOT setsid — absent on stock macOS). Polls `gh pr view <pr_url> --json
# state,headRefOid` every LOOMWRIGHT_MERGE_WATCH_INTERVAL seconds (default 60),
# doubling the wait on a gh error up to 900s and resetting on success. That read
# never names statusCheckRollup: the rollup is a SECOND `gh pr view` made only
# for an armed settle re-check (below), so a rollup the forge cannot serve never
# hides a merge.
#   A FAILED POLL logs ONE line naming why: `merge-watch: gh pr view failed —
#            next poll in <n>s (exit <rc>: <gh stderr, one line, ≤300 chars>)` —
#            gh's stderr goes to the gitignored `<run_id>.merge-watch.gh-stderr`,
#            never /dev/null (run automate-2026-11-08-175120 failed 18 polls in 7h
#            with the cause discarded). LOOMWRIGHT_MERGE_WATCH_FAIL_NOTIFY (default
#            4, ~14 min of backoff) consecutive failures ⇒ ONE ## Progress line +
#            ONE notify naming the last error (and `every poll since launch` when no
#            read ever succeeded); a later good read re-arms it with one `works
#            again` line. The watcher keeps retrying either way.
#   MERGED ⇒ `automate-helpers.sh closeout <runfile> <item> <pr_url>` (NO
#            --session-id: it takes the run lock as `automate-closeout:<run_id>`).
#            Its output is classified, never assumed a success:
#              - TRANSIENT (`skipped — run lock held`, `skipped — gh
#                unavailable`, `skipped — pr not merged (…)` — the forge
#                contradicting this watcher's own MERGED read — or no output):
#                retried on a later poll with the gh-error backoff, within the
#                lifetime cap;
#              - any OTHER lone `closeout: skipped — …` guard line: terminal —
#                one ## Progress line + a notify naming it, exit;
#              - otherwise (closeout got past its guards): its output is piped to
#                `automate-helpers.sh closeout-settle <runfile> <item> --pr <pr_url>
#                --cleanup <--cleanup, default ask> --record-marker` (the ONE leftover
#                handler, same holder pin): safe leftovers are cleaned under auto;
#                every leftover left over is named in ONE ## Progress line
#                (`closeout leftover for <pr>: <step> — <detail> [<class>] to salvage:
#                <command>; …` + settle's marker line; every ## Progress line is written
#                through `progress-append --unpath`, so it names paths repo-relative or `~/…`, never an
#                absolute path the metadata scrub refuses) and in the notify — never
#                dropped — and settle writes the `<run_id>.closeout-leftover` marker
#                once ## Current reads done (otherwise the next RECONCILE closes the
#                item out again); then ONE success notify (notify-desktop.sh +
#                send-webhook.sh, both fail-safe), exit.
#   CLOSED ⇒ one `gone` ## Progress line + notify, exit — no cleanup (§4's
#            `gone` rules stand).
#   Lifetime cap LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS (default 259200 = 72h) ⇒
#            one ## Progress line, exit. When the watcher HAS read MERGED but
#            closeout kept returning a transient skip until the cap, the line
#            and a failure-style notify both say so and name the last skip
#            reason (never "resume after the merge" — the merge was observed).
#   SETTLE RE-CHECK (automate-followups/31): while OPEN, when ## Current names
#            THIS item + PR and carries `- escalation_cause: check_pending` or
#            `check_red_unrelated` with a non-null check + a sha equal to the
#            PR's current headRefOid (read, with the rollup, by the re-check's own
#            `gh pr view --json headRefOid,statusCheckRollup` — made only while the
#            line is armed; a failed read is no report this poll and never gates the
#            MERGED read; a different head latches that line silent), each poll also
#            reads that ONE check — `gh run view <run_id> --json
#            attempt,status,conclusion,headSha` when a run id is recorded, else
#            `gh api repos/<o>/<r>/commits/<sha>/check-runs` by name. check_pending reports at the first completed
#            attempt >= the recorded one; check_red_unrelated only at a NEWER
#            attempt (> recorded — a human rerun); `now mergeable` also needs
#            every OTHER rollup check completed and non-red. The report is ONE ## Progress
#            line — `now mergeable: <check> green on <sha> (attempt <n>)` or `still
#            failing: <check> <conclusion> — rerun: gh run rerun <run_id> --failed
#            (attempt <n>)` (the command is PRINTED for the owner, never
#            executed) — plus ONE
#            notify of gate type `automate_escalation_recheck` (both name the
#            attempt observed), then a latch keyed on the line's content (a
#            re-park's fresh line re-arms it; across a restart the gitignored
#            sidecar `<run_id>.merge-watch-reported` — the item, PR and line content
#            last reported — silences only that identical line); the watcher keeps
#            watching for the merge. Any other cause, or no line ⇒ no check
#            polling at all (today's behavior).
#            LANE SETTLE (drain-slow-ci): after a `now mergeable` report on a check_pending line, when this run
#            file is a lane's (its checkout's .supervisor/lane.json names lane, primary and parent_run_id — any
#            mode), it runs `automate-auto-resume.sh fire <parent run file> --trigger checks_settled --lane <L>`
#            once (the report's own latch): that script re-reads the facts and resumes the lane, whose RECONCILE
#            settle re-drains one round at that head and whose GATE writes the park (READY, gate-eval under
#            auto_merge). The watcher still writes no park itself. LOOMWRIGHT_AUTO_RESUME_ARM=0 skips it.
#   AUTO-RESUME (single-lane and per-PR mode only): after a closeout that got past its guards, when this
#            run file is a single-lane lane's (lane.json `"single_lane": true`) or a per-PR lane's
#            (`"per_pr": true`, the profile's `wave: off`), it runs `automate-auto-resume.sh fire
#            <parent run file> --trigger wave_closed --pr <pr_url>` — that script decides whether the parent
#            run continues (skills/automate-loop/lanes.md §"Auto-resume"); LOOMWRIGHT_AUTO_RESUME_ARM=0 skips it.
#   HEAD-MOVED NOTICE (run automate-2026-12-17-202218, lane L2, PR #1233): while OPEN and ## Current parks
#            THIS item + PR `awaiting_merge` (its `- ready_sha:`) or `escalated` on a head-tied check cause (its
#            escalation sha), a PR head that moved on the forge past that sha — the checkout still at it, GitHub's
#            compare reading `ahead` / behind_by 0 — gets ONE `head moved:` ## Progress line + ONE notify of gate
#            type `automate_head_moved` naming the re-drain (`/automate --resume`; a lane's lane-launch
#            --resume-run, or the coordinator's lane-base-check), latched per head (sidecar
#            `<run_id>.merge-watch-head-reported`). The re-drain itself is RECONCILE's (ns_head_moved_due).
# It never merges, pushes, approves or reruns anything, never picks/RUNs a
# Queue item, never invokes `/autonomous`, never reads a review.
#
# SINGLE INSTANCE PER RUN: marker `<runfile dir>/<run_id>.merge-watch` (TSV
# pid/pr_url/started; gitignored under `.supervisor/automate/*` because it is
# not `*.md`). A live marker pid is trusted only after `ps -ww -p <pid> -o
# command=` shows an automate-merge-watch.sh process carrying the marker's
# pr_url (a recycled pid is never signalled — it is reclaimed as stale):
#   - same pr_url ⇒ `merge-watch: already running pid=<p>`, exit 0 — UNLESS the live
#     watcher runs an OLDER install's script (the `<X.Y.Z>/scripts/` directory of its
#     command-line path, strictly older than this script's; both must be known):
#     after a plugin upgrade it is stopped through its own `--stop` (or the same TERM
#     when its script file is gone), and once it is verified gone this watcher claims
#     the marker, with one `upgraded watcher pid=<p> (<old>) to <new>` ## Progress
#     line. If it does not stop it keeps watching and this launch exits — one watcher
#     per PR, never two, never none;
#   - a DIFFERENT pr_url (the run parked a later item) ⇒ the old watcher is
#     replaced: TERM (its trap removes its marker; sleeps are interruptible
#     `sleep & wait`), KILL only if it is still alive after 60s (e.g. mid-
#     closeout — the closeout child itself runs on), one `## Progress` line
#     naming the PR that is no longer watched, then this watcher starts;
#   - `ps` unavailable ⇒ cannot verify ⇒ `already running … (cannot verify)`.
# A dead pid ⇒ reclaimed. The marker is removed on every exit of the owning
# watcher (EXIT trap; TERM/INT/HUP exit through it), and a launch only ever
# removes the marker it inspected. Only the launch that wins the marker
# registers itself (`proc-registry.sh register --kind merge-watch`, its own pid,
# --max-lifetime = the cap below), fail-safe: a registry failure never changes
# the watcher.
# Closeout from ANY caller ends the watcher of the PR it closed out: closeout's
# step 7c runs `--stop <runfile> <pr_url>`, which signals the marker pid only when
# is_our_watcher confirms it for that same pr_url, and never its own ancestor (the
# watcher running that closeout). Before this, a `--resume` closeout left the
# watcher polling a merged PR until someone killed it.
# Count watchers by the marker pid (or `ps -o ppid` lineage), NEVER by `pgrep -f`:
# every `$(…)` command substitution here forks a subshell carrying the same argv,
# so `pgrep -f automate-merge-watch` mid-poll shows two processes for ONE
# watcher (the s3-g "two watchers" observation was this counting artifact).
#
# The closeout's run lock must name the CLOSEOUT PROCESS as its holder, so a
# closeout that died without its trap leaves a lock reclaimable once it is
# dead (dead pid + the 1800s TTL) — never the launching Claude session, and
# never a long-lived ancestor (run-lock.sh's ancestor walk is no longer gated
# on a Claude-only variable, so a watcher started under any live non-shell
# would otherwise record THAT). Two parts: CLAUDE_PID / CLAUDECODE are unset
# HERE as well as by the launcher, and the closeout runs through
# `bash -c 'LOOMWRIGHT_HOLDER_PID=$$; …; exec env "$@"'`, which pins the
# holder to its own pid (`exec` + `env`'s exec keep it, so `$$` IS the
# closeout) — run-lock.sh records `pid_source holder_env`. Resolution order:
# docs/ARCHITECTURE_CONTRACTS.md §"Run lock".
#
# HONEST LIMIT — ## Progress writes are not locked: progress() appends through
# `automate-helpers.sh progress-append` WITHOUT the run lock. progress-append
# rewrites the whole run file (temp file + rename), so a writer racing the same
# run file in that window loses one update — this watcher's line or the other
# writer's change, whichever rename lands first — though neither leaves a torn
# file. The notify for a lost line is still sent.
#
# Always exits 0. bash 3.2 / BSD-userland safe (no `timeout`; `sleep` only).
# Seams: LOOMWRIGHT_GH_BIN, LOOMWRIGHT_JQ_BIN (same as automate-helpers.sh).

set -uo pipefail
unset CLAUDE_PID CLAUDECODE

GH="${LOOMWRIGHT_GH_BIN:-gh}"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
HERE="$(cd "$(dirname "$0")" 2>/dev/null && pwd -P)"
# NET_PR_UNREAD: network_back's "its own PR read failed" hold text (net-transient.sh, its one copy). No library ⇒
# empty ⇒ net_back_check latches after any fire, as a watcher without this change would.
. "$HERE/net-transient.sh" 2>/dev/null || { NET_PR_UNREAD=""; net_retry_count() { echo 0; }; }

MARKER=""
marker_field() { awk -F'\t' -v k="$1" '$1==k{print $2; exit}' "$MARKER" 2>/dev/null; }

# is_our_watcher <pid> <pr_url> — 0: <pid> is an automate-merge-watch.sh process
# watching <pr_url>; 1: it is not (a recycled pid, or already gone); 2: cannot
# tell (no `ps`). Only a 0 is ever signalled.
is_our_watcher() {
  local cmd
  [ -n "$2" ] || return 1
  command -v ps >/dev/null 2>&1 || return 2
  cmd="$(ps -ww -p "$1" -o command= 2>/dev/null)"
  case "$cmd" in *automate-merge-watch.sh*) ;; *) return 1 ;; esac
  case "$cmd" in *" $2"|*" $2 "*) return 0 ;; esac
  return 1
}

# is_ancestor <pid> — 0 when <pid> is this process or one of its ancestors (a ppid
# walk, bounded). A closeout the watcher itself runs reaches `--stop` with the
# watcher above it, and must not stop its own caller (the watcher would then exit
# without its closeout notify).
is_ancestor() {
  local p="$$" n=0
  while [ -n "$p" ] && [ "$p" -gt 1 ] && [ "$n" -lt 64 ]; do
    [ "$p" = "$1" ] && return 0
    p="$(ps -o ppid= -p "$p" 2>/dev/null | tr -d ' ')"
    case "$p" in ''|*[!0-9]*) return 1 ;; esac
    n=$((n + 1))
  done
  return 1
}

# ---- install versions (run automate-2026-12-09-005520) ----------------------
# After 18.11.9 was installed, pid 20774 still ran …/loomwright/18.11.7/scripts/automate-merge-watch.sh and
# pid 62478 …/18.11.8/…: a same-PR launch only said `already running`, so a resume under the new install never
# replaced them and the old scripts kept running. The install version is the `<X.Y.Z>` directory right above
# `scripts/` in the script's path (the plugin cache layout); a path without one (a dev checkout) has none.
mw_ver_of() { printf '%s\n' "$1" | sed -n 's|.*/\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)/scripts/automate-merge-watch\.sh$|\1|p'; }
mw_self_ver() { mw_ver_of "$HERE/automate-merge-watch.sh"; }
# mw_ver_lt <a> <b> — 0 when version a is strictly older than b (numeric X.Y.Z)
mw_ver_lt() {
  [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$1" ]
}
# mw_script_of <pid> — the automate-merge-watch.sh path in <pid>'s command line (one token), else empty
mw_script_of() {
  ps -ww -p "$1" -o command= 2>/dev/null | awk '{ for (i = 1; i <= NF; i++) if ($i ~ /automate-merge-watch\.sh$/) { print $i; exit } }'
}
# mw_stale <pid> <pr_url> — prints `stale <old> <new>` and returns 0 ONLY when <pid> is our watcher of <pr_url>
# (is_our_watcher) AND both its script's install version and this script's are known AND its is strictly older;
# else prints `current` / `unknown — <reason>` and returns 1 (never replace on a guess: an unknown keeps watching)
mw_stale() {
  local sp ov nv
  is_our_watcher "$1" "$2" || { echo "unknown — pid $1 is not a verified watcher of $2"; return 1; }
  sp="$(mw_script_of "$1")"; ov="$(mw_ver_of "$sp")"; nv="$(mw_self_ver)"
  [ -n "$ov" ] || { echo "unknown — no install version in ${sp:-its command line}"; return 1; }
  [ -n "$nv" ] || { echo "unknown — no install version in $HERE"; return 1; }
  if mw_ver_lt "$ov" "$nv"; then echo "stale $ov $nv"; return 0; fi
  echo "current"; return 1
}
# ---- --stale-check <pid> <pr_url> (the driver's resume check; read-only) ----
if [ "${1:-}" = --stale-check ]; then
  case "${2:-}" in ''|*[!0-9]*) echo "unknown — usage: automate-merge-watch.sh --stale-check <pid> <pr_url>"; exit 0 ;; esac
  mw_stale "$2" "${3:-}"; exit 0
fi

# ---- --stop <runfile> <pr_url> (closeout, from every path) ------------------
# Stops THIS run's live watcher of <pr_url> once its PR has been closed out, so a
# close-out the watcher did not run itself (`/automate --resume`'s RECONCILE,
# closeout-others, the --auto-merge SYNC) never leaves it polling a merged PR.
# Guarded exactly like the replace path above it: only a marker pid that
# is_our_watcher confirms for the SAME pr_url is signalled (TERM — its EXIT trap
# removes the marker; KILL only if it outlives 10s), never a recycled pid, never
# a watcher of another PR of the run, never the calling watcher. Prints ONE line
# — `merge-watch: stopped pid=<p> watching <pr>` or `merge-watch: stop skipped —
# <reason>` — and always exits 0.
if [ "${1:-}" = --stop ]; then
  s_rf="${2:-}"; s_pr="${3:-}"; S="merge-watch: stop skipped —"
  if [ -z "$s_rf" ] || [ -z "$s_pr" ]; then echo "$S usage: automate-merge-watch.sh --stop <runfile> <pr_url>"; exit 0; fi
  s_dir="$(cd "$(dirname "$s_rf")" 2>/dev/null && pwd -P)" || { echo "$S run file directory not found"; exit 0; }
  MARKER="$s_dir/$(basename "$s_rf" .md).merge-watch"
  [ -f "$MARKER" ] || { echo "$S no watcher marker"; exit 0; }
  s_pid="$(marker_field pid)"; s_mpr="$(marker_field pr_url)"
  case "$s_pid" in ''|*[!0-9]*) echo "$S unreadable marker pid"; exit 0 ;; esac
  [ "$s_mpr" = "$s_pr" ] || { echo "$S the run's watcher watches ${s_mpr:-an unknown PR}, not $s_pr"; exit 0; }
  kill -0 "$s_pid" 2>/dev/null || { echo "$S watcher pid=$s_pid is not running"; exit 0; }
  is_ancestor "$s_pid" && { echo "$S pid=$s_pid is the calling watcher"; exit 0; }
  is_our_watcher "$s_pid" "$s_pr"; s_v=$?
  [ "$s_v" -ne 2 ] || { echo "$S cannot verify pid=$s_pid (ps unavailable)"; exit 0; }
  [ "$s_v" -eq 0 ] || { echo "$S pid=$s_pid is not a merge watcher of $s_pr (not signalled)"; exit 0; }
  kill -TERM "$s_pid" 2>/dev/null
  i=0; while kill -0 "$s_pid" 2>/dev/null && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
  if kill -0 "$s_pid" 2>/dev/null && is_our_watcher "$s_pid" "$s_pr"; then kill -KILL "$s_pid" 2>/dev/null; sleep 0.2; fi
  if kill -0 "$s_pid" 2>/dev/null && is_our_watcher "$s_pid" "$s_pr"; then echo "$S could not stop watcher pid=$s_pid"; exit 0; fi
  # a TERMed watcher's trap removed its marker; after a KILL remove the one we inspected
  [ "$(marker_field pid)" = "$s_pid" ] && rm -f "$MARKER" 2>/dev/null
  echo "merge-watch: stopped pid=$s_pid watching $s_pr"; exit 0
fi

runfile="${1:-}"; item="${2:-}"; pr_url="${3:-}"
if [ -z "$runfile" ] || [ -z "$item" ] || [ -z "$pr_url" ]; then
  echo "merge-watch: skipped — usage: automate-merge-watch.sh <runfile> <item> <pr_url> [--cleanup auto|ask]"; exit 0
fi
# --cleanup auto|ask (default ask; a missing or other value is ask): handed to closeout-settle as is.
cleanup=ask
shift 3
while [ "$#" -gt 0 ]; do
  case "$1" in
    --cleanup) case "${2:-}" in auto|ask) cleanup="$2" ;; *) cleanup=ask ;; esac
               case "${2:-}" in ''|--*) shift ;; *) shift 2 ;; esac ;;
    *) shift ;;
  esac
done
if [ ! -f "$runfile" ]; then echo "merge-watch: skipped — run file not found"; exit 0; fi
rf_dir="$(cd "$(dirname "$runfile")" 2>/dev/null && pwd -P)" || { echo "merge-watch: skipped — run file not found"; exit 0; }
rf_abs="$rf_dir/$(basename "$runfile")"
run_id="$(basename "$runfile" .md)"
MARKER="$rf_dir/$run_id.merge-watch"
# the settle re-check's restart latch (not `*.md` ⇒ gitignored, never in a trail);
# kept across exits on purpose: a stale one silences only a byte-identical line.
REPORTED="$rf_dir/$run_id.merge-watch-reported"
# the head-moved notice's restart latch (not `*.md` ⇒ gitignored): item, PR and the head last reported
HM_REPORTED="$rf_dir/$run_id.merge-watch-head-reported"
# the network-back latch (automate-followups/41; not `*.md` ⇒ gitignored): item, PR and the park line last handed on
NET_REPORTED="$rf_dir/$run_id.merge-watch-net-reported"
# one poll's gh stderr (gitignored, not `*.md`); removed on exit. Read back into the
# failure line, so a broken gh names itself instead of a bare "failed".
GH_ERR="$rf_dir/$run_id.merge-watch.gh-stderr"
root="$(git -C "$rf_dir" rev-parse --show-toplevel 2>/dev/null)"
[ -n "$root" ] && cd "$root" 2>/dev/null

interval="${LOOMWRIGHT_MERGE_WATCH_INTERVAL:-60}"
case "$interval" in ''|*[!0-9]*) interval=60 ;; esac
max="${LOOMWRIGHT_MERGE_WATCH_MAX_SECONDS:-259200}"
case "$max" in ''|*[!0-9]*) max=259200 ;; esac
# N consecutive failed polls ⇒ ONE ## Progress line + ONE notify (re-armed by a good read).
# 4 at the default interval is ~14 min (polls at 0/120/360/840s): long enough to ride out
# a network blip, short enough that a gh that never works does not go unreported for a night.
fail_notify="${LOOMWRIGHT_MERGE_WATCH_FAIL_NOTIFY:-4}"
# 0 is not "never" and not "every failure": it is invalid like empty/non-numeric and falls
# back to 4. `1` already means "report the first failed poll" (one report per streak).
case "$fail_notify" in ''|*[!0-9]*|0) fail_notify=4 ;; esac
BACKOFF_CAP=900

now() { date +%s; }
iso() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# Every ## Progress line goes through `progress-append --unpath`: the run file is pushed to the metadata branch,
# whose scrub refuses a path under the owner's home (meta-sync.d/scrub.sh `home_path`), and one such line made the
# lane's metadata push fail and lane-remove refuse the lane (run automate-2026-12-17-202218: L1, L2 and L4 recorded
# `marker written — /Users/<u>/…/<run>-L1.closeout-leftover`). Paths under the repo root are written
# root-relative, then ones under HOME as `~/…`. The local marker (not *.md, never pushed) and the notify keep
# settle's absolute paths.
progress() { bash "$HERE/automate-helpers.sh" progress-append "$rf_abs" "$(iso) merge-watch: $1" --unpath >/dev/null 2>&1; return 0; }
# notify_as <gate_type> <msg> — desktop + webhook, both fail-safe.
notify_as() {
  local gt="$1" msg="$2" payload
  payload="$("$JQ" -cn --arg t "$gt" --arg m "$msg" '{hook_event_name:"Notification",notification_type:$t,message:$m}' 2>/dev/null)"
  [ -n "$payload" ] && printf '%s' "$payload" | bash "$HERE/notify-desktop.sh" >/dev/null 2>&1 </dev/null
  bash "$HERE/send-webhook.sh" --event-type gate --gate-type "$gt" --context "$msg" >/dev/null 2>&1 </dev/null
  return 0
}
notify() { notify_as automate_merge_watch "$1"; }

# ---- single instance (per run: one marker, one watched PR) -----------------
replaced=""; upgraded=""
if [ -f "$MARKER" ]; then
  opid="$(marker_field pid)"; opr="$(marker_field pr_url)"
  case "$opid" in ''|*[!0-9]*) opid="" ;; esac
  if [ -n "$opid" ] && [ "$opid" != "$$" ] && kill -0 "$opid" 2>/dev/null; then
    is_our_watcher "$opid" "$opr"; v=$?
    if [ "$v" -eq 2 ]; then
      echo "merge-watch: already running pid=$opid (cannot verify it: ps unavailable)"; exit 0
    elif [ "$v" -eq 0 ] && [ "$opr" = "$pr_url" ]; then
      # Same PR. An OLDER install's watcher is replaced (an upgrade); anything else keeps it.
      st="$(mw_stale "$opid" "$pr_url")" || { echo "merge-watch: already running pid=$opid"; exit 0; }
      ov="$(printf '%s' "$st" | cut -d' ' -f2)"; nv="$(printf '%s' "$st" | cut -d' ' -f3)"
      # Stopped ONLY through its own sanctioned path: the old install's `--stop <runfile> <pr_url>` (TERM, its
      # EXIT trap removes its marker), or — its script file already gone — the same TERM that --stop sends.
      osp="$(mw_script_of "$opid")"
      if [ -f "$osp" ] && [ -r "$osp" ]; then
        bash "$osp" --stop "$rf_abs" "$pr_url" </dev/null >/dev/null 2>&1
      else
        kill -TERM "$opid" 2>/dev/null
      fi
      i=0; while kill -0 "$opid" 2>/dev/null && is_our_watcher "$opid" "$opr" && [ "$i" -lt 75 ]; do sleep 0.2; i=$((i + 1)); done
      if kill -0 "$opid" 2>/dev/null && is_our_watcher "$opid" "$opr"; then
        # it still watches the PR: keep it (never zero watchers, never two)
        echo "merge-watch: already running pid=$opid (an older install, $ov; it did not stop — still watching)"; exit 0
      fi
      upgraded="$opid ($ov) to $nv"
    elif [ "$v" -eq 0 ]; then
      # Our watcher, but for ANOTHER PR of this run: the run has moved on, so
      # replace it (TERM — its trap removes its marker; KILL only if it has not
      # exited within 60s, e.g. mid-closeout).
      kill -TERM "$opid" 2>/dev/null
      i=0; while kill -0 "$opid" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.2; i=$((i + 1)); done
      if kill -0 "$opid" 2>/dev/null && is_our_watcher "$opid" "$opr"; then
        kill -KILL "$opid" 2>/dev/null; sleep 0.2
      fi
      if kill -0 "$opid" 2>/dev/null && is_our_watcher "$opid" "$opr"; then
        echo "merge-watch: skipped — could not stop watcher pid=$opid for $opr"; exit 0
      fi
      replaced="$opid"
    fi
    # v == 1: a live pid that is not our watcher (recycled) — stale, reclaimed.
  fi
  # reclaim only the marker we inspected (never one a concurrent launch wrote)
  [ "$(marker_field pid)" = "$opid" ] && rm -f "$MARKER" 2>/dev/null
fi
if ! ( set -C; printf 'pid\t%s\npr_url\t%s\nstarted\t%s\n' "$$" "$pr_url" "$(iso)" > "$MARKER" ) 2>/dev/null; then
  echo "merge-watch: already running pid=$(marker_field pid)"; exit 0
fi

SLEEP_PID=""
cleanup() {
  [ -n "$SLEEP_PID" ] && kill "$SLEEP_PID" 2>/dev/null
  [ "$(marker_field pid)" = "$$" ] && rm -f "$MARKER" "$GH_ERR" 2>/dev/null
  return 0
}
trap cleanup EXIT
trap 'exit 0' TERM INT HUP
# Process registry (proc-registry.sh — its header is the contract): only the launch that WON the marker
# registers, as its own pid, with THIS watcher's resolved lifetime cap. Fail-safe and fully redirected:
# `register` always exits 0 and nothing it prints reaches this watcher's log.
bash "$HERE/proc-registry.sh" register --pid "$$" --kind merge-watch --purpose "merge watcher for $pr_url (item $item)" --runfile "$rf_abs" --run-id "$run_id" --max-lifetime "$max" --stop-hint "kill -TERM $$ (its EXIT trap removes $MARKER)" </dev/null >/dev/null 2>&1 || true
# nap <s> — an interruptible sleep: `wait` returns at once on a trapped TERM, so
# a replacing launch never waits out a 60s/900s foreground `sleep`.
nap() { sleep "$1" & SLEEP_PID=$!; wait "$SLEEP_PID" 2>/dev/null; SLEEP_PID=""; return 0; }

if [ -n "$upgraded" ]; then
  progress "upgraded watcher pid=$upgraded for $pr_url (the old install's script stopped; this install watches it now)"
  echo "merge-watch: upgraded pid=$upgraded watching $pr_url"
fi
if [ -n "$replaced" ]; then
  progress "replaced watcher pid=$replaced for $opr (now watching $pr_url); $opr is no longer watched — run /automate --resume after it merges"
  echo "merge-watch: replaced pid=$replaced watching $opr"
fi

# ---- settle re-check (automate-followups/31) --------------------------------
# esc_fields — prints `<cause>|<check>|<run_id>|<attempt>|<sha>` when the run
# file's ## Current names THIS item + PR and carries an `- escalation_cause:` line.
esc_fields() {
  awk -v it="$item" -v pr="$pr_url" '
    function fld(l, k,   n, a, i) {
      n = split(l, a, / \| /)
      for (i = 1; i <= n; i++) { sub(/^- /, "", a[i]); if (index(a[i], k ": ") == 1) return substr(a[i], length(k) + 3) }
      return ""
    }
    /^## Current/ && !s { s = 1; c = 1; next }
    /^## / { c = 0 }
    c && /^- item: / { mine = (fld($0, "item") == it && fld($0, "pr") == pr) }
    c && /^- escalation_cause: / { e = $0 }
    END { if (mine && e != "") printf "%s|%s|%s|%s|%s\n", fld(e, "escalation_cause"), fld(e, "check"), fld(e, "run_id"), fld(e, "attempt"), fld(e, "sha") }
  ' "$rf_abs" 2>/dev/null
}
# recheck_done latches for ONE line content only: esc_seen holds the esc_fields
# output it applies to, and the poll loop resets the latch whenever that content
# changes (a re-park's fresh line, a line appearing after PICK's `running` dropped
# it) — never a permanent latch on an absent or stale line.
recheck_done=0
esc_seen=""
# esc_recheck <esc_fields_line> — one settle poll of the recorded check; reports at
# most once per line content. Once the line is armed (a re-checkable cause, a check
# and a sha) it reads `gh pr view --json headRefOid,statusCheckRollup` itself — the
# poll's state read never carries the rollup — and compares THAT call's head with
# the rollup it returned: the recorded sha must be the PR's CURRENT head (a stale
# line — a later push, or a line left from another item — is latched silent for that
# line), and `now mergeable` additionally needs every OTHER rollup entry completed
# and non-red. A failed rollup read is no report this poll (re-read next poll).
esc_recheck() {
  local f="${1:-}" pv cause chk rid att sha rec owner_repo j st concl a hs head others key
  [ -n "$f" ] || { recheck_done=1; return 0; }
  IFS='|' read -r cause chk rid att sha <<<"$f"
  case "$cause" in check_pending|check_red_unrelated) ;; *) recheck_done=1; return 0 ;; esac
  case "$chk" in ''|null) recheck_done=1; return 0 ;; esac
  case "$sha" in ''|null|*[!0-9a-fA-F]*) recheck_done=1; return 0 ;; esac
  [ "${#sha}" -ge 7 ] || { recheck_done=1; return 0; }   # the sha is prefix-compared below
  pv="$("$GH" pr view "$pr_url" --json headRefOid,statusCheckRollup 2>/dev/null)" || return 0
  head="$(printf '%s' "$pv" | "$JQ" -r '.headRefOid // empty' 2>/dev/null)"
  case "$head" in ''|*[!0-9a-fA-F]*) return 0 ;; esac   # unreadable head ⇒ no report this poll
  case "$head" in "$sha"*) ;; *) case "$sha" in "$head"*) ;; *) recheck_done=1; return 0 ;; esac ;; esac
  case "$rid" in ''|null|*[!0-9]*) rid="" ;; esac
  case "$att" in ''|null|*[!0-9]*) att="" ;; esac
  # check_red_unrelated reports only on a NEWER attempt: no run id/attempt ⇒ nothing to compare
  if [ "$cause" = check_red_unrelated ] && { [ -z "$rid" ] || [ -z "$att" ]; }; then recheck_done=1; return 0; fi
  if [ -n "$rid" ]; then
    j="$("$GH" run view "$rid" --json attempt,status,conclusion,headSha 2>/dev/null)" || return 0
    a="$(printf '%s' "$j" | "$JQ" -r '.attempt // empty' 2>/dev/null)"
    hs="$(printf '%s' "$j" | "$JQ" -r '.headSha // empty' 2>/dev/null)"
    st="$(printf '%s' "$j" | "$JQ" -r '.status // empty | ascii_downcase' 2>/dev/null)"
    concl="$(printf '%s' "$j" | "$JQ" -r '.conclusion // empty | ascii_downcase' 2>/dev/null)"
    # the run must be for the recorded sha — an absent headSha is no evidence (no report)
    case "$hs" in ''|*[!0-9a-fA-F]*) return 0 ;; "$sha"*) ;; *) case "$sha" in "$hs"*) ;; *) return 0 ;; esac ;; esac
  else
    owner_repo="$(printf '%s' "$pr_url" | sed -n 's#^https://[^/]*/\([^/]*/[^/]*\)/pull/[0-9][0-9]*.*#\1#p')"
    [ -n "$owner_repo" ] || { recheck_done=1; return 0; }
    j="$("$GH" api "repos/$owner_repo/commits/$sha/check-runs?per_page=100" 2>/dev/null)" || return 0
    j="$(printf '%s' "$j" | "$JQ" -c --arg c "$chk" '[.check_runs[]? | select(.name == $c)] | sort_by(.started_at // "") | last // empty' 2>/dev/null)"
    [ -n "$j" ] || return 0
    st="$(printf '%s' "$j" | "$JQ" -r '.status // empty | ascii_downcase' 2>/dev/null)"
    concl="$(printf '%s' "$j" | "$JQ" -r '.conclusion // empty | ascii_downcase' 2>/dev/null)"
    rid="$(printf '%s' "$j" | "$JQ" -r '(.details_url // "") | capture("/runs/(?<id>[0-9]+)").id // empty' 2>/dev/null)"
    a="${att:-1}"
  fi
  case "$a" in ''|*[!0-9]*) return 0 ;; esac
  [ "$st" = completed ] || return 0
  rec="${att:-1}"
  if [ "$cause" = check_pending ]; then [ "$a" -ge "$rec" ] || return 0
  else [ "$a" -gt "$rec" ] || return 0; fi
  if [ "$concl" = success ]; then
    # every OTHER rollup check must be completed and non-red (an unreadable rollup,
    # or any pending/red/unknown entry, ⇒ no report this poll — re-read next poll)
    others="$(printf '%s' "$pv" | "$JQ" -r --arg c "$chk" '
      if (.statusCheckRollup | type) != "array" then "unreadable" else
      [ .statusCheckRollup[] | select((.name // .context // "") != $c)
        | if has("state") and (has("status") | not)
            then (.state // "" | ascii_upcase | select(. != "SUCCESS"))
            else ((.status // "" | ascii_upcase) as $s | (.conclusion // "" | ascii_upcase) as $k
                  | select($s != "COMPLETED" or ($k | IN("SUCCESS","NEUTRAL","SKIPPED") | not)) | "x")
          end ] | length | tostring end' 2>/dev/null)"
    [ "$others" = 0 ] || return 0
  fi
  recheck_done=1
  # idempotent across a restart, keyed on the escalation line itself: silent only
  # when THIS item + PR + line content was already reported (recorded before the
  # report, so a crash between the two loses a report rather than doubling it).
  key="$(printf '%s\t%s\t%s' "$item" "$pr_url" "$f")"
  [ "$(cat "$REPORTED" 2>/dev/null)" = "$key" ] && return 0
  printf '%s\n' "$key" > "$REPORTED" 2>/dev/null
  if [ "$concl" = success ]; then
    progress "now mergeable: $chk green on $sha (attempt $a)"
    notify_as automate_escalation_recheck "$pr_url now mergeable — $chk green on $sha (attempt $a); /automate item $item (run $run_id) still waits for a human merge"
    echo "merge-watch: now mergeable: $chk green on $sha (attempt $a)"
    [ "$cause" = check_pending ] && lane_settle_fire
  else
    progress "still failing: $chk ${concl:-unknown} — rerun: gh run rerun ${rid:-<run_id>} --failed (attempt $a)"
    notify_as automate_escalation_recheck "$pr_url still failing — $chk ${concl:-unknown} on $sha (attempt $a); rerun: gh run rerun ${rid:-<run_id>} --failed (/automate item $item, run $run_id)"
    echo "merge-watch: still failing: $chk ${concl:-unknown} (attempt $a)"
  fi
  return 0
}

# ---- head-moved notice (run automate-2026-12-17-202218, lane L2, PR #1233) ---------
# park_fields — `<status>|<cause>|<parked sha>` when ## Current names THIS item + PR parked awaiting_merge (the
# parked sha its `- ready_sha:` line) or escalated (its `- escalation_cause:` line's cause and sha); else nothing.
park_fields() {
  awk -v it="$item" -v pr="$pr_url" '
    function fld(l, k,   n, a, i) {
      n = split(l, a, / \| /)
      for (i = 1; i <= n; i++) { sub(/^- /, "", a[i]); if (index(a[i], k ": ") == 1) return substr(a[i], length(k) + 3) }
      return ""
    }
    /^## Current/ && !s { s = 1; c = 1; next }
    /^## / { c = 0 }
    c && /^- item: / { mine = (fld($0, "item") == it && fld($0, "pr") == pr); st = fld($0, "status") }
    c && /^- escalation_cause: / { e = $0 }
    c && /^- ready_sha: / { rs = fld($0, "ready_sha") }
    END {
      if (!mine) exit
      if (st == "escalated" && e != "") printf "escalated|%s|%s\n", fld(e, "escalation_cause"), fld(e, "sha")
      else if (st == "awaiting_merge" && rs != "") printf "awaiting_merge|-|%s\n", rs
    }' "$rf_abs" 2>/dev/null
}
# head_moved_check <pr head> — while the item is parked (awaiting_merge on a READY drain, or escalated on a head-tied
# check cause: check_pending | check_red_unrelated | check_red), a PR head that moved ON THE FORGE past the parked sha —
# this checkout still AT the parked sha, GitHub's compare <checkout>...<head> reading `ahead` / behind_by 0, the shape
# the lane's RECONCILE re-drains (automate-next-step.sh ns_head_moved_due) — gets ONE ## Progress line + ONE
# `automate_head_moved` notify naming how the item gets back to a fix pass: the new head's review has not been read
# by any drain, and the watcher never reads reviews, pushes or re-drains itself. Latched per new head (in memory and
# across a restart in the gitignored `<run_id>.merge-watch-head-reported`); the compare is read once per new head.
# Any other park, an unreadable field, a checkout off the parked sha, or another compare ⇒ nothing; a failed or
# unreadable compare latches nothing, so the next poll reads it again.
hm_checked=""
head_moved_check() {
  local h="${1:-}" pf st cause ps l o r cmp cst
  [[ "$h" =~ ^[0-9a-f]{40}$ ]] || return 0
  [ "$h" != "$hm_checked" ] || return 0
  pf="$(park_fields)"; [ -n "$pf" ] || return 0
  IFS='|' read -r st cause ps <<<"$pf"
  [ "$st" = awaiting_merge ] || case "$cause" in check_pending|check_red_unrelated|check_red) ;; *) return 0 ;; esac
  [[ "$ps" =~ ^[0-9a-f]{7,40}$ ]] || return 0
  case "$h" in "$ps"*) return 0 ;; esac                  # the head is still the parked sha
  l="$(git -C "${root:-.}" rev-parse -q --verify HEAD 2>/dev/null)"
  [[ "$l" =~ ^[0-9a-f]{40}$ ]] || return 0
  case "$l" in "$ps"*) ;; *) return 0 ;; esac            # the checkout moved itself: not a forge-side move
  [ "$(cat "$HM_REPORTED" 2>/dev/null)" = "$(printf '%s\t%s\t%s' "$item" "$pr_url" "$h")" ] && { hm_checked="$h"; return 0; }
  [[ "$pr_url" =~ ^https?://[^/]+/([^/]+)/([^/]+)/pull/[0-9]+ ]] || return 0
  o="${BASH_REMATCH[1]}"; r="${BASH_REMATCH[2]}"
  # a failed or unreadable compare is no answer: nothing latched, the next poll reads it again (as esc_recheck);
  # only a readable status latches this head — `ahead`/0 reports below, anything else stays silent for it
  cmp="$("$GH" api "repos/$o/$r/compare/$l...$h" 2>/dev/null)" || return 0
  cst="$(printf '%s' "$cmp" | "$JQ" -r '.status // empty' 2>/dev/null)"
  [ -n "$cst" ] || return 0
  hm_checked="$h"
  [ "$cst" = ahead ] || return 0
  [ "$(printf '%s' "$cmp" | "$JQ" -r '.behind_by // empty' 2>/dev/null)" = 0 ] || return 0
  printf '%s\t%s\t%s\n' "$item" "$pr_url" "$h" > "$HM_REPORTED" 2>/dev/null
  [ "$st" = escalated ] && st="escalated $cause"
  progress "head moved: $pr_url parked $st at $ps; its head is now $h (moved on the forge) — no drain has read that head's review. Re-drain: /automate --resume of this run (a lane: lane-launch <lane> --resume-run $run_id, or the coordinator's --resume, whose lane-base-check names it); merging still needs a clean review of $h"
  notify_as automate_head_moved "$pr_url head moved on the forge to $h while parked ($st at $ps) — its review is unread by any drain; re-drain it with /automate --resume (item $item, run $run_id)"
  echo "merge-watch: head moved: $ps -> $h (parked $st)"
  return 0
}

# single_lane_parent — the PARENT run file when this run file is a single-lane or per-PR lane's (its
# checkout's .supervisor/lane.json carries "single_lane": true or "per_pr": true and names the primary and
# the parent run); else nothing. A per-PR lane's merge closes its own item, so the parent continues: it
# closes the lane out, re-passes the other ready lanes on the new base and starts the next item.
single_lane_parent() {
  local lj="${root:-$rf_dir/../..}/.supervisor/lane.json" p r
  "$JQ" -e '.single_lane == true or .per_pr == true' "$lj" >/dev/null 2>&1 || return 0
  p="$("$JQ" -r '.primary // empty' "$lj" 2>/dev/null)"; r="$("$JQ" -r '.parent_run_id // empty' "$lj" 2>/dev/null)"
  [ -n "$p" ] && [ -n "$r" ] && [ -f "$p/.supervisor/automate/$r.md" ] && printf '%s' "$p/.supervisor/automate/$r.md"
  return 0
}

# lane_settle_fire — a lane's check_pending park whose checks went green at the parked head: hand it to
# automate-auto-resume.sh checks_settled (which re-reads every fact and resumes the lane's own RECONCILE settle).
# Not a lane, an unreadable lane.json, or the auto-resume callers disarmed ⇒ nothing (the `now mergeable` line stands).
lane_settle_fire() {
  local lj="${root:-$rf_dir/../..}/.supervisor/lane.json" p r l
  [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ] || return 0
  p="$("$JQ" -r '.primary // empty' "$lj" 2>/dev/null)"; r="$("$JQ" -r '.parent_run_id // empty' "$lj" 2>/dev/null)"
  l="$("$JQ" -r '.lane // empty' "$lj" 2>/dev/null)"
  case "$l" in L[0-9]|L[0-9][0-9]) ;; *) return 0 ;; esac
  [ -n "$p" ] && [ -n "$r" ] && [ -f "$p/.supervisor/automate/$r.md" ] || return 0
  bash "$HERE/automate-auto-resume.sh" fire "$p/.supervisor/automate/$r.md" --trigger checks_settled --lane "$l" </dev/null 2>&1
  return 0
}

# ---- network back (automate-followups/41; run automate-2026-12-17-202218, lane L6, PR #1253) -----------------------
# net_back_check — while OPEN and ## Current parks THIS item + PR `escalated` with `escalation_cause: network` (the drain
# stopped because GitHub was unreachable), a poll that READ the PR is the evidence GitHub answers again. ONCE per park
# line (in memory and across a restart in the gitignored `<run_id>.merge-watch-net-reported`; a re-park's fresh line
# re-arms it): a lane's run file ⇒ `automate-auto-resume.sh fire <parent run file> --trigger network_back --lane <L>`
# (it re-reads every fact, counts the automatic retries against LOOMWRIGHT_NETWORK_RETRY_MAX and resumes the lane,
# whose RECONCILE re-drains under the claim — ns_network_redrain_due); anything else ⇒ ONE ## Progress line + ONE
# notify of gate type `automate_network_back` naming `/automate --resume`. The watcher itself never re-drains, pushes
# or takes the claim. LOOMWRIGHT_AUTO_RESUME_ARM=0 makes a lane take the plain-run report instead of the fire.
net_back_check() {
  local pf st cause l key lj p r ln
  pf="$(park_fields)"; [ -n "$pf" ] || return 0
  IFS='|' read -r st cause _ <<<"$pf"
  [ "$st" = escalated ] && [ "$cause" = network ] || return 0
  l="$(awk '/^## Current/ && !s { s = 1; c = 1; next } /^## / { c = 0 } c && /^- escalation_cause: / { print; exit }' "$rf_abs" 2>/dev/null)"
  # The key carries the PR's `network retry <k>:` count: a re-drain that hits the same error again re-parks with a
  # byte-identical line, and only the count (RECONCILE writes one line per re-drain) tells that new park from the old
  # one. The trigger's own bound (LOOMWRIGHT_NETWORK_RETRY_MAX, then one notify) decides what a new park gets.
  key="$(printf '%s\t%s\t%s\t%s' "$item" "$pr_url" "$l" "$(net_retry_count "$rf_abs" "$pr_url")")"
  [ "$(cat "$NET_REPORTED" 2>/dev/null)" = "$key" ] && return 0
  lj="${root:-$rf_dir/../..}/.supervisor/lane.json"
  p="$("$JQ" -r '.primary // empty' "$lj" 2>/dev/null)"; r="$("$JQ" -r '.parent_run_id // empty' "$lj" 2>/dev/null)"
  ln="$("$JQ" -r '.lane // empty' "$lj" 2>/dev/null)"
  case "$ln" in L[0-9]|L[0-9][0-9]) ;; *) ln="" ;; esac
  if [ -n "$ln" ] && [ -n "$p" ] && [ -n "$r" ] && [ -f "$p/.supervisor/automate/$r.md" ] && [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ]; then
    echo "merge-watch: network back: $pr_url reads again — handing $ln to auto-resume network_back"
    local fo; fo="$(bash "$HERE/automate-auto-resume.sh" fire "$p/.supervisor/automate/$r.md" --trigger network_back --lane "$ln" </dev/null 2>&1)"
    printf '%s\n' "$fo"
    # The latch goes on only once the trigger reached an outcome. Its own PR read failing (GitHub gone again since
    # this poll) is no outcome: leave the latch off so the next poll that reads the PR hands the lane over again.
    if [ -n "${NET_PR_UNREAD:-}" ]; then case "$fo" in *"$NET_PR_UNREAD"*) return 0 ;; esac; fi
    printf '%s\n' "$key" > "$NET_REPORTED" 2>/dev/null
  else
    printf '%s\n' "$key" > "$NET_REPORTED" 2>/dev/null
    progress "network back: $pr_url reads again after its drain stopped on the network — re-drain it with /automate --resume (a lane: lane-launch <lane> --resume-run $run_id)"
    notify_as automate_network_back "$pr_url reads again — its drain stopped because GitHub was unreachable; re-drain it with /automate --resume (item $item, run $run_id)"
    echo "merge-watch: network back: $pr_url (reported)"
  fi
  return 0
}

echo "merge-watch: started pid=$$ pr=$pr_url interval=${interval}s cap=${max}s"
start="$(now)"
wait_s="$interval"
co_wait="$interval"
merged_seen=0   # this watcher has read MERGED at least once
last_skip=""    # the last transient closeout skip reason (why it retried)
fails=0         # consecutive failed `gh pr view` polls
read_ok=0       # at least one poll has read a state
fail_reported=0 # the current failure streak has been reported
# gh_err_detail <rc> — one line naming why THIS poll failed: gh's exit status and the
# first 300 chars of its stderr, collapsed to one line (empty stderr is said so).
gh_err_detail() {
  local e
  e="$(tr '\r\n\t' '   ' < "$GH_ERR" 2>/dev/null | sed 's/   */ /g; s/^ //; s/ $//' | cut -c1-300)"
  if [ "$1" -ne 0 ]; then printf 'exit %s: %s' "$1" "${e:-no stderr}"
  else printf 'exit 0 but no .state in its output%s' "${e:+ (stderr: $e)}"; fi
}
while :; do
  if [ $(( $(now) - start )) -ge "$max" ]; then
    if [ "$merged_seen" -eq 1 ]; then
      # The merge WAS observed; closeout never got past a transient skip.
      progress "lifetime cap (${max}s) reached — $pr_url is MERGED but closeout never ran (last skip: ${last_skip:-unknown}); run /automate --resume to close it out"
      notify "$pr_url merged but /automate closeout could not run for $item (run $run_id): lifetime cap reached, last skip: ${last_skip:-unknown}"
      echo "merge-watch: lifetime cap reached (merged; closeout never ran — ${last_skip:-unknown})"; exit 0
    fi
    progress "lifetime cap (${max}s) reached watching $pr_url — stopped; run /automate --resume after the merge"
    echo "merge-watch: lifetime cap reached"; exit 0
  fi
  view="$("$GH" pr view "$pr_url" --json state,headRefOid 2>"$GH_ERR")"; rc=$?
  state="$(printf '%s' "$view" | "$JQ" -r '.state // empty' 2>/dev/null)"
  if [ "$rc" -ne 0 ] || [ -z "$state" ]; then
    wait_s=$(( wait_s * 2 )); [ "$wait_s" -ge 1 ] || wait_s=1
    [ "$wait_s" -le "$BACKOFF_CAP" ] || wait_s="$BACKOFF_CAP"
    fails=$((fails + 1))
    detail="$(gh_err_detail "$rc")"
    echo "merge-watch: gh pr view failed — next poll in ${wait_s}s ($detail)"
    if [ "$fails" -ge "$fail_notify" ] && [ "$fail_reported" -eq 0 ]; then
      fail_reported=1
      if [ "$read_ok" -eq 0 ]; then since="every poll since launch"; else since="$fails consecutive polls"; fi
      progress "gh pr view $pr_url has failed $since ($fails) — last: $detail; a merge is not closed out until gh works (still retrying, backoff up to ${BACKOFF_CAP}s)"
      notify "/automate merge watcher cannot read $pr_url — gh pr view failed $since ($fails); last: $detail (item $item, run $run_id)"
    fi
    nap "$wait_s"; continue
  fi
  if [ "$fail_reported" -eq 1 ]; then
    progress "gh pr view $pr_url works again after $fails failed polls"
  fi
  fails=0; fail_reported=0; read_ok=1
  wait_s="$interval"
  case "$state" in
    MERGED)
      merged_seen=1
      # The holder pin (comment block above): the closeout process is the lock holder.
      out="$(bash -c 'LOOMWRIGHT_HOLDER_PID=$$; export LOOMWRIGHT_HOLDER_PID; exec env "$@"' _ \
        bash "$HERE/automate-helpers.sh" closeout "$rf_abs" "$item" "$pr_url" 2>/dev/null)"
      [ -n "$out" ] && printf '%s\n' "$out"
      guard=""
      # A lone `closeout: skipped — …` line is a guard that stopped closeout
      # before any step ran; the lock-held skip follows the brief-repair line.
      if [ -n "$out" ] && [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = "1" ]; then
        case "$out" in "closeout: skipped — "*) guard="${out#closeout: skipped — }" ;; esac
      fi
      why=""
      case "$out" in
        "") why="no output" ;;
        *"closeout: skipped — run lock held"*) why="run lock held" ;;
      esac
      case "$guard" in "gh unavailable"|"pr not merged"*) why="$guard" ;; esac
      if [ -n "$why" ]; then
        last_skip="$why"
        # own backoff (the poll's wait_s resets on every successful gh read)
        co_wait=$(( co_wait * 2 )); [ "$co_wait" -ge 1 ] || co_wait=1
        [ "$co_wait" -le "$BACKOFF_CAP" ] || co_wait="$BACKOFF_CAP"
        echo "merge-watch: closeout did not run ($why) — retry in ${co_wait}s"
        nap "$co_wait"; continue
      fi
      if [ -n "$guard" ]; then
        progress "closeout for $pr_url could not run — skipped: $guard; run /automate --resume"
        notify "$pr_url merged but /automate closeout could not run for $item (run $run_id): $guard"
        echo "merge-watch: closeout skipped — $guard"; exit 0
      fi
      # closeout got past its guards: its output goes to the ONE leftover handler (closeout-settle,
      # automate-trail.d/closeout-settle.sh — its header is the contract), never classified here. It cleans
      # safe leftovers only under --cleanup auto and owns the marker (--record-marker, passed unconditionally:
      # the ## Current gate is settle's). The same holder pin as the closeout child above.
      settled="$(printf '%s\n' "$out" | bash -c 'LOOMWRIGHT_HOLDER_PID=$$; export LOOMWRIGHT_HOLDER_PID; exec env "$@"' _ \
        bash "$HERE/automate-helpers.sh" closeout-settle "$rf_abs" "$item" --pr "$pr_url" --cleanup "$cleanup" --record-marker 2>/dev/null)"
      [ -n "$settled" ] && printf '%s\n' "$settled"
      # every row left over, named: `<step> — <detail> [<class>] would run|to salvage: <command>`
      left="$(printf '%s\n' "$settled" | awk -F'\t' '
        $1 == "leftover" { v = ($7 == "safe") ? "would run" : "to salvage"; printf "%s%s — %s [%s] %s: %s", (n++ ? "; " : ""), $5, $6, $7, v, $8 }
        $1 == "run_lock_held" { printf "%s%s — %s [not cleaned: a live process holds the run lock]", (n++ ? "; " : ""), $5, $6 }')"
      if [ -z "$left" ] && [ "$(printf '%s\n' "$settled" | tail -n 1)" != complete ]; then
        left="settle — closeout-settle gave no verdict [unsafe — nothing was classified] to salvage: bash automate-helpers.sh closeout-settle $rf_abs $item --pr $pr_url"
      fi
      cleaned="$(printf '%s\n' "$settled" | sed -n 's/^closeout-settle: cleaned \([^ ]* [^ ]*\) — .*/\1/p' | awk '{ printf "%s%s", (n++ ? ", " : ""), $0 }')"
      mline="$(printf '%s\n' "$settled" | sed -n 's/^closeout-settle: //p' | grep '^marker ' | tail -n 1)"
      lnote=""
      if [ -n "$left" ]; then
        progress "closeout leftover for $pr_url: $left${mline:+; $mline}"
        lnote="; close-out leftover: $left${mline:+ ($mline)}"
      fi
      [ -z "$cleaned" ] || lnote="; cleaned $cleaned$lnote"
      # single-lane mode: the lane's close-out ends its one-item wave — continue the PARENT run
      # (automate-auto-resume.sh decides; it holds on every "never" condition and on the opt-out)
      ar="$(single_lane_parent)"
      if [ -n "$ar" ] && [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ]; then
        notify "$pr_url merged — /automate closeout ran for $item (run $run_id)$lnote; auto-resume decides the next item"
        bash "$HERE/automate-auto-resume.sh" fire "$ar" --trigger wave_closed --pr "$pr_url" </dev/null 2>&1
      else
        notify "$pr_url merged — /automate closeout ran for $item (run $run_id)$lnote; the next item waits for your go"
      fi
      echo "merge-watch: closeout done"; exit 0 ;;
    CLOSED)
      progress "$item gone — $pr_url closed unmerged (no cleanup; §4 gone rules)"
      notify "$pr_url closed unmerged — /automate item $item is gone (run $run_id)"
      echo "merge-watch: pr closed unmerged"; exit 0 ;;
    *) esc_now="$(esc_fields)"
       [ "$esc_now" = "$esc_seen" ] || { esc_seen="$esc_now"; recheck_done=0; }
       [ "$recheck_done" -eq 1 ] || esc_recheck "$esc_now"
       head_moved_check "$(printf '%s' "$view" | "$JQ" -r '.headRefOid // empty' 2>/dev/null)"
       net_back_check
       nap "$interval" ;;
  esac
done
