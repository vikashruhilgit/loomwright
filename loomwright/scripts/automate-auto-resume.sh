#!/usr/bin/env bash
# automate-auto-resume.sh — resume a `/automate --parallel N` run the owner started, without a click.
# PROTOCOL AUTHORITY: `skills/automate-loop/lanes.md` §"Auto-resume". A run the owner started is a run the
# owner wants finished: this script resumes it when a parked step has a mechanical way forward. It is pure
# bash — no model decides anything here — and it only ever runs commands the plugin already has:
#
#   trigger       when                                              what it runs
#   wave_closed   the wave PR (single-lane mode: the lane's PR)     a coordinator session:
#                 merged and was closed out                         `/loomwright:automate --resume <run_id>`
#   install       a lane parked `escalated` on an escalation_cause  `lane-launch <lane> --resume-run <lane run>`
#                 that the installed version handles (the table
#                 docs/escalation-cause-fixes.tsv — never a guess)
#   answer        the owner answered a lane question and the lane   `lane-answer <lane> --deliver-pending` (a
#                 did not relaunch within LOOMWRIGHT_AUTO_RESUME_    HELD answer) | `lane-launch <lane> --continue`
#                 ANSWER_WAIT seconds (default 300)                 (an answer written, the lane stalled after it)
#   hold_released automate-hold.sh released a run or lane hold      per lane: `lane-answer --deliver-pending` (an
#                 (the owner's `release`, or the owner's rule's     answer kept while held) | `lane-launch --continue`
#                 calm period) — it marks the hold `releasing`      (a `held_for_load` lane) | `lane-launch --resume-run` (a
#                 and fires this, then clears the line              lane that parked `load_hold` mid-item); then, run-
#                                                                   wide only, the coordinator's `--resume` when `run-lock.sh probe`
#                                                                   reads clear (a parallel run with no live driver,
#                                                                   or a sequential run parked `load_hold`).
#                 `--lane L<n>` limits it to that lane (a lane release; never the coordinator)
#   checks_settled the merge watcher saw every check green at the  `lane-launch <lane> --resume-run <lane run>`:
#                 head ONE lane parked `escalated` check_pending    the lane's RECONCILE settle (ns_settle_due)
#                 at (`--lane L<n>` required; drain-slow-ci)        re-enters the drain for one round at that head
#                                                                   and GATE parks it READY (gate-eval under
#                                                                   auto_merge) — nothing here declares READY
#   network_back  the merge watcher read the PR again after ONE     `lane-launch <lane> --resume-run <lane run>`:
#                 lane parked `escalated` network (its drain stopped  the lane's RECONCILE network re-drain
#                 because GitHub was unreachable; `--lane L<n>`       (ns_network_redrain_due) retakes the claim and
#                 required; automate-followups/41)                   runs the drain's next round at that head; at
#                                                                   LOOMWRIGHT_NETWORK_RETRY_MAX (default 3)
#                                                                   automatic retries it notifies the owner instead
#   queue_added   the owner added items to the run's Queue          a coordinator session:
#                 (automate-queue.sh add, after its write)          `/loomwright:automate --resume <run_id>`, whose
#                                                                   fill plans the new rows (lanes.md "Refill")
#   parallel_raised the owner raised a live per-PR run's lane      the same coordinator `--resume` as queue_added,
#                 count (automate-lanes.sh lane-parallel, after     whose fill starts lanes in the new free slots
#                 its write)                                        (a lowered count fires nothing)
#   load_cleared  lane-wait saw admission pass for ONE lane HELD    `lane-launch <lane> --continue` (the lane has a
#                 at launch (`held_for_load`); `--lane L<n>` is     recorded session) | `lane-launch <lane>` (it never
#                 required. lane-launch's own gate decides: a       started one); never the coordinator
#                 launch HELD again (exit 4) is quiet — no Progress
#                 line, no notification; lane-wait backs off
#
# It NEVER resumes (one `hold — <reason>` line, nothing run) when:
#   - the run is held (automate-hold.sh): `hold — run held by <by> since <ts>` — for every trigger; a lane held on
#     its own is skipped by install and answer (only its own hold_released brings it back);
#   - the run is not a `--parallel` coordinator run, or its `## Status` is not `running` (hold_released: a
#     sequential run too, and `paused` with `pause_reason: load_hold`);
#   - the owner stopped or paused it: `## Run Config` `- auto_resume: off …` (`set <rf> auto_resume off`);
#   - the token ceiling was hit: `pause_reason: token_ceiling` on the run or on any lane;
#   - a question to the owner is open: any lane `awaiting_input`, or holding an unanswered question (install,
#     wave_closed, queue_added and parallel_raised; answer's, hold_released's and load_cleared's lane actions start a
#     lane, never a coordinator, and a lane asks through its own inbox; answer skips a lane whose own question is open);
#   - (wave_closed only) the owner chose "pause after each wave": `- pause_after_wave: on`;
#   - (wave_closed, queue_added and parallel_raised) another driver is live: `run-lock.sh probe` reads `run_lock_held …`
#     (for queue_added and parallel_raised the live driver's lane-wait reports the add or the raise and that driver
#     fills — lane-wait's `queue` event).
# install, when unsure (the lane's park version is unreadable), resumes nothing and notifies the owner once.
#
# Usage:
#   automate-auto-resume.sh decide <parent_runfile> --trigger wave_closed|queue_added|parallel_raised|install|answer|hold_released|load_cleared|checks_settled|network_back [--pr <url>]
#        [--installed X.Y.Z] [--lane L<n>]
#        READ-ONLY. One line per action it would take — `resume coordinator — …`, `resume <lane> <action> — …`,
#        `notify — …` — or ONE `hold — <reason>` line. Exit 0.
#   automate-auto-resume.sh fire <parent_runfile> --trigger <t> [--pr <url>] [--installed X.Y.Z] [--lane L<n>] [--delay S]
#        decide, under the run's resume CLAIM, then act. Every action writes ONE `## Progress` line
#        `auto-resume: <trigger> — <detail> — <outcome>`; a held wave_closed writes `auto-resume: held — …`.
#        A refused --deliver-pending is recorded once: again only when its reason or the kept answer changes (or on
#        hold_released, the owner's own act). Prints `auto-resume: …` lines. Exit 0 (fail SAFE: a resumer never breaks its caller).
#   automate-auto-resume.sh scan [--root <dir>] [--installed X.Y.Z] [--detach]
#        every running coordinator run under <root> (default: this checkout): fire install, then answer.
#        Skipped in a lane clone. --detach (the SessionStart caller) runs it in the background and honours
#        LOOMWRIGHT_AUTO_RESUME_ARM; under host mode (LOOMWRIGHT_HOST_MODE=1) it does nothing — the host scans.
#   automate-auto-resume.sh watch-wave <parent_runfile> <wave_pr_url>
#        poll the wave PR; MERGED ⇒ `fire --trigger wave_closed --pr <url>`; CLOSED ⇒ one Progress line.
#        One watcher per run (marker `<run_id>.wave-watch`); lifetime cap LOOMWRIGHT_AUTO_RESUME_WAVE_MAX_S.
#   automate-auto-resume.sh arm-wave-watch <parent_runfile> <wave_pr_url>   (wave-build) detached watch-wave
#   automate-auto-resume.sh arm-answer <parent_runfile>                     (lane-answer) detached delayed fire
#   automate-auto-resume.sh set <parent_runfile> pause_after_wave|auto_resume on|off
#        the ONE writer of the two `## Run Config` lines (+ one Progress line).
#
# TWO RESUMERS NEVER BOTH DRIVE A RUN. `fire` first creates `<run_id>.auto-resume.claim` with O_EXCL
# (`set -C`); a second resumer finds it and prints `auto-resume: held — claimed by pid <p> …`. The claim names
# its holder (pid + start time): the firing process while it decides and acts; after a coordinator spawn, the
# spawned session — the claim lives as long as that session does, and at least LOOMWRIGHT_AUTO_RESUME_CLAIM_GRACE
# seconds (default 300: a host launcher returns before its coordinator takes the run lock). A claim whose holder is gone (or a recycled
# pid) is reclaimed under a second O_EXCL guard file, so two reclaimers never both win. A lane action releases
# the claim when done: the lane's own launch lock and liveness check refuse a second launch. A coordinator
# resume also needs `run-lock.sh probe` clear, so it never starts beside a live coordinator.
#
# Launch authority: the run's start was the owner's command; an auto-resume carries it forward under the owner's
# standing rule "starting a run means finishing it", and passes `--owner-command 'auto-resume <trigger> of run
# <run_id> (started by the owner)'` to the lane commands — never a peer message's or a lane's words.
#
# LOOMWRIGHT_AUTO_RESUME_ARM=0 disarms the AUTOMATIC callers (arm-wave-watch, arm-answer, scan --detach, the
# merge watcher's single-lane fire); hermetic-test-env.sh exports it. A direct `fire` is unaffected.
# Seams: LOOMWRIGHT_GH_BIN, LOOMWRIGHT_JQ_BIN, LOOMWRIGHT_AUTO_RESUME_LANES (automate-lanes.sh),
#   LOOMWRIGHT_AUTO_RESUME_RUN_LOCK (run-lock.sh), LOOMWRIGHT_AUTO_RESUME_FIXES (the cause table),
#   LOOMWRIGHT_AUTO_RESUME_STATUS_JSON (a file standing in for `lane-status <rf> --json`),
#   LOOMWRIGHT_AUTO_RESUME_LAUNCHER (an executable that starts the coordinator: `<exe> <primary> <run_id>
#   <prompt> <trigger>`; a host that runs coordinators itself sets it), LOOMWRIGHT_AUTO_RESUME_ANSWER_WAIT,
#   LOOMWRIGHT_AUTO_RESUME_WAVE_INTERVAL, LOOMWRIGHT_AUTO_RESUME_WAVE_MAX_S.
# bash 3.2 / BSD-userland safe.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)"
# The whole-rollup judgement (checks_settled), shared with the drain, wait-for-checks.sh and the merge gate. A missing
# library judges every rollup unreadable, so checks_settled holds: fail CLOSED.
# shellcheck source=checks-rollup.sh disable=SC1091
. "$HERE/checks-rollup.sh" 2>/dev/null \
  || checks_rollup_judge() { printf '{"verdict":"unreadable","red":[],"pending":[],"ignored":[],"judged":[]}\n'; return 3; }
SELF="$HERE/automate-auto-resume.sh"
GH="${LOOMWRIGHT_GH_BIN:-gh}"
# The one network-error pattern (automate-followups/41); a missing library retries nothing (one read, as before).
# A missing library counts no retry line, so the bound can never be passed: fail CLOSED (the trigger holds below).
. "$HERE/net-transient.sh" 2>/dev/null || { net_transient() { return 1; }; net_retry_count() { echo 999999; }
  NET_PR_UNREAD='does not read OPEN'; }   # the watcher, without the library too, latches whatever it reads
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
LANES="${LOOMWRIGHT_AUTO_RESUME_LANES:-$HERE/automate-lanes.sh}"
HELPERS="$HERE/automate-helpers.sh"
RUN_LOCK="${LOOMWRIGHT_AUTO_RESUME_RUN_LOCK:-$HERE/run-lock.sh}"
HOLD="$HERE/automate-hold.sh"
FIXES="${LOOMWRIGHT_AUTO_RESUME_FIXES:-$HERE/../docs/escalation-cause-fixes.tsv}"
ANSWER_WAIT="${LOOMWRIGHT_AUTO_RESUME_ANSWER_WAIT:-300}"
case "$ANSWER_WAIT" in ''|*[!0-9]*) ANSWER_WAIT=300 ;; esac
TAB="$(printf '\t')"

# the headless coordinator's tool policy: the lane allowlist and the lane merge / force-push tripwire
# (automate-lanes.sh LANE_ALLOWED_TOOLS / LANE_DISALLOWED_FIXED — test-automate-auto-resume.sh pins the parity)
AR_ALLOWED_TOOLS="Bash,Read,Edit,Write,Glob,Grep,Task,Agent,AskUserQuestion"
AR_DISALLOWED_FIXED="Bash(gh pr merge:*),Bash(gh pr merge *),Bash(*--admin*),Bash(gh api *pulls/*/merge*),Bash(gh api *mergePullRequest*),Bash(gh api *enablePullRequestAutoMerge*),Bash(git push --force:*),Bash(git push -f:*),Bash(git push --force-with-lease:*),Bash(git push *--force*)"
AR_SYS="You are a HEADLESS /automate coordinator (claude -p) that automate-auto-resume.sh started to continue a run the owner started. No owner is present: every question gate takes its named can't-ask branch, and you never answer a lane question yourself. Wait in the FOREGROUND for background work; never end your turn to wait for it."

now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
now_s() { date +%s; }
# _ar_epoch <iso UTC> — seconds since the epoch, BSD then GNU date; prints nothing when unreadable
_ar_epoch() {
  date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$1" +%s 2>/dev/null || date -u -d "$1" +%s 2>/dev/null || true
}
# _ar_ver_lt <a> <b> — 0 when version a is strictly older than b (numeric X.Y.Z)
_ar_ver_lt() {
  [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$1" ]
}
_ar_is_ver() { [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# ---- run file readers ---------------------------------------------------------------------------
_ar_is_run_file() { env LC_ALL=C grep -q '^# Automate Run:' "$1" 2>/dev/null; }
_ar_status() { awk '/^## Status:/ { sub(/^## Status:[[:space:]]*/, ""); sub(/[[:space:]].*$/, ""); print; exit }' "$1" 2>/dev/null; }
# _ar_rc_get <rf> <key> — the value of `- <key>: <v>` inside ## Run Config (up to ` | ` or a trailing ` — …`).
# Whitespace around `-` and `:` is tolerated, as automate-next-step.sh's ns_parallel reads the same marker;
# _ar_rc_set matches the same pattern, so it replaces such a line rather than adding a second one.
# Keys are fixed identifiers ([a-z_]), so they are safe inside the regex.
_ar_rc_get() {
  awk -v k="$2" 'BEGIN { re = "^-[[:space:]]*" k "[[:space:]]*:" } /^## / { c = ($0 ~ /^## Run Config/); next }
    c && match($0, re) { v = substr($0, RLENGTH + 1); sub(/^[[:space:]]+/, "", v); sub(/ \| .*$/, "", v); sub(/ — .*$/, "", v); sub(/[[:space:]]+$/, "", v); print v; exit }' "$1" 2>/dev/null
}
# _ar_cur_get <rf> <key> — the value of `<key>: <v>` on a `## Current` line (first match)
_ar_cur_get() {
  awk -v k="$2" '/^## / { c = ($0 ~ /^## Current/); next }
    c { n = split($0, a, / \| /); for (i = 1; i <= n; i++) { f = a[i]; sub(/^- /, "", f)
          if (index(f, k ": ") == 1) { v = substr(f, length(k) + 3); sub(/[[:space:]].*$/, "", v); print v; exit } } }' "$1" 2>/dev/null
}
# _ar_rc_set <rf> <key> <value> — replace the `- <key>:` line in ## Run Config, else append it to the block
_ar_rc_set() {
  local rf="$1" tmp
  tmp="$(mktemp "$rf.XXXXXX")" || return 1
  AR_LINE="- $2: $3" AR_KEY="$2" awk '
    BEGIN { line = ENVIRON["AR_LINE"]; re = "^-[[:space:]]*" ENVIRON["AR_KEY"] "[[:space:]]*:" }
    /^## / { if (c && !done) { print line; done = 1 } c = ($0 ~ /^## Run Config/); print; next }
    c && $0 ~ re { if (!done) { print line; done = 1 } next }
    { print }
    END { if (c && !done) print line }' "$rf" > "$tmp" && mv -f "$tmp" "$rf" || { rm -f "$tmp"; return 1; }
}
_ar_progress() { bash "$HELPERS" progress-append "$AR_RF" "$(now_utc) auto-resume: $1" >/dev/null 2>&1; return 0; }
_ar_notify() {
  local payload
  payload="$("$JQ" -cn --arg m "$1" '{hook_event_name:"Notification",notification_type:"automate_auto_resume",message:$m}' 2>/dev/null)"
  [ -n "$payload" ] && printf '%s' "$payload" | bash "$HERE/notify-desktop.sh" >/dev/null 2>&1 </dev/null
  bash "$HERE/send-webhook.sh" --event-type gate --gate-type automate_auto_resume --context "$1" >/dev/null 2>&1 </dev/null
  return 0
}

# _ar_ctx <parent_runfile> — sets AR_RF (absolute), AR_DIR, AR_RUN, AR_PRIMARY; 1 when not a run file
_ar_ctx() {
  local d
  [ -n "${1:-}" ] && [ -f "$1" ] || return 1
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 1
  AR_DIR="$d"; AR_RF="$d/$(basename "$1")"; AR_RUN="$(basename "$1" .md)"
  AR_PRIMARY="$(cd "$d/../.." 2>/dev/null && pwd -P)"
  _ar_is_run_file "$AR_RF"
}
_ar_lanes_json() {
  if [ -n "${LOOMWRIGHT_AUTO_RESUME_STATUS_JSON:-}" ]; then cat "$LOOMWRIGHT_AUTO_RESUME_STATUS_JSON" 2>/dev/null
  else bash "$LANES" lane-status "$AR_RF" --json 2>/dev/null </dev/null; fi
}
_ar_installed() {
  if [ -n "${AR_INSTALLED:-}" ]; then printf '%s' "$AR_INSTALLED"; return 0; fi
  "$JQ" -r '.version // empty' "$HERE/../.claude-plugin/plugin.json" 2>/dev/null
}
# _ar_park_version <lane_path> <lane> — the loomwright version of the lane's LAST session (its stream log's
# last system/init), i.e. the install that wrote the park; nothing when unreadable
_ar_park_version() {
  local log; log="$(dirname "$1")/$2.stream.log"
  [ -f "$log" ] || return 0
  grep '^{' "$log" 2>/dev/null | "$JQ" -r -R 'fromjson? | select(.type == "system" and .subtype == "init")
    | ([.plugins[]? | select(.name == "loomwright") | .version] | first) // empty' 2>/dev/null | tail -n 1
}
_ar_fix_for() { awk -F'\t' -v c="$1" '/^#/ || NF < 2 { next } $1 == c { print $2; exit }' "$FIXES" 2>/dev/null; }

# ---- the decision -------------------------------------------------------------------------------
# _ar_records <trigger> — prints one TSV record per action (kind, lane, path, action, arg, detail) or one
# `hold<TAB><reason>` record. Reads only.
AR_PR=""; AR_INSTALLED=""; AR_LANE=""
AR_KIND_LANE=lane   # the record kind _ar_act runs as a lane action
# _ar_lane_held <lane> — 0 when that lane is held on its own (its <run>.<lane>.hold record reads `held`)
_ar_lane_held() { case "$(sed -n 1p "$AR_DIR/$AR_RUN.$1.hold" 2>/dev/null)" in "held | "*) return 0 ;; esac; return 1; }
_ar_records() {
  local trig="$1" st v j bad lp pv probe lane rid cause fix now pf held at last a
  # a held run resumes nothing, whatever the trigger (automate-hold.sh; a `releasing` hold is the way back itself)
  v="$(bash "$HOLD" check "$AR_RF" 2>/dev/null)" && { printf 'hold\trun held by %s\n' "${v#hold: }"; return 0; }
  if [ "$trig" = hold_released ]; then _ar_records_released; return 0; fi
  if [ "$trig" = load_cleared ]; then _ar_records_load_cleared; return 0; fi
  if [ "$trig" = checks_settled ]; then _ar_records_checks_settled; return 0; fi
  if [ "$trig" = network_back ]; then _ar_records_network_back; return 0; fi
  [ -n "$(_ar_rc_get "$AR_RF" parallel)" ] || { printf 'hold\tnot a --parallel coordinator run\n'; return 0; }
  st="$(_ar_status "$AR_RF")"
  [ "$st" = running ] || { printf 'hold\trun status is %s, not running\n' "${st:-unreadable}"; return 0; }
  v="$(_ar_rc_get "$AR_RF" auto_resume)"
  [ "$v" != off ] || { printf 'hold\tthe owner stopped auto-resume for this run (auto_resume: off)\n'; return 0; }
  [ "$(_ar_cur_get "$AR_RF" pause_reason)" != token_ceiling ] || { printf 'hold\tthe run token ceiling was hit\n'; return 0; }
  j="$(_ar_lanes_json)"
  "$JQ" -e 'type == "object" and (.lanes | type) == "array"' >/dev/null 2>&1 <<<"$j" \
    || { printf 'hold\tlane status unreadable (fail closed)\n'; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.pause_reason == "token_ceiling") | .lane] | join(" ")' <<<"$j" 2>/dev/null)"
  [ -z "$bad" ] || { printf 'hold\tthe token ceiling was hit (%s)\n' "$bad"; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.state == "awaiting_input" or (((.questions // []) | length) > 0 and .state != "answer_pending"))
    | .lane + " " + (((.questions // [])[0].id) // "question")] | join(", ")' <<<"$j" 2>/dev/null)"
  # `answer` starts only lanes, each on its own answer, so a question in another lane is no reason to keep it waiting
  # (the hold is for a coordinator started with no owner present to ask); its rows below skip a lane that asks itself
  [ -z "$bad" ] || [ "$trig" = answer ] || { printf 'hold\ta question to the owner is open (%s)\n' "$bad"; return 0; }
  case "$trig" in
    wave_closed)
      [ "$(_ar_rc_get "$AR_RF" pause_after_wave)" != on ] \
        || { printf 'hold\tpause_after_wave is on — the owner resumes each wave (/automate --resume %s)\n' "$AR_RUN"; return 0; }
      [ -n "$AR_PR" ] || { printf 'hold\twave_closed needs --pr <url>\n'; return 0; }
      v="$("$GH" pr view "$AR_PR" --json state --jq .state 2>/dev/null </dev/null)"
      [ "$v" = MERGED ] || { printf 'hold\t%s is not merged (%s)\n' "$AR_PR" "${v:-unreadable}"; return 0; }
      probe="$(bash "$RUN_LOCK" probe --root "$AR_PRIMARY" 2>/dev/null </dev/null | head -n 1)"
      case "$probe" in
        run_lock_clear) ;;
        *) printf 'hold\tanother driver is live (%s)\n' "${probe:-run-lock probe unreadable}"; return 0 ;;
      esac
      printf 'coordinator\t-\t-\tresume\t-\t%s merged\n' "$AR_PR" ;;
    queue_added|parallel_raised)
      if [ "$trig" = queue_added ]; then v="the added items"; else v="the raised count of items run at once"; fi
      probe="$(bash "$RUN_LOCK" probe --root "$AR_PRIMARY" 2>/dev/null </dev/null | head -n 1)"
      case "$probe" in
        run_lock_clear) ;;
        *) printf 'hold\tanother driver is live (%s); its lane-wait reports %s\n' "${probe:-run-lock probe unreadable}" "$v"; return 0 ;;
      esac
      if [ "$trig" = queue_added ]; then printf 'coordinator\t-\t-\tresume\t-\tthe owner added items to the Queue\n'
      else printf 'coordinator\t-\t-\tresume\t-\tthe owner raised how many items run at once\n'; fi ;;
    install)
      v="$(_ar_installed)"
      _ar_is_ver "$v" || { printf 'hold\tinstalled version unreadable\n'; return 0; }
      "$JQ" -r '.lanes[] | select(.state == "escalated" or (.state != "running" and .run_status == "escalated"))
        | [.lane, .path, .run_id] | @tsv' <<<"$j" 2>/dev/null | while IFS="$TAB" read -r lane lp rid; do
        _ar_lane_held "$lane" && continue
        cause="$(_ar_cur_get "$lp/.supervisor/automate/$rid.md" escalation_cause)"
        [ -n "$cause" ] || continue
        fix="$(_ar_fix_for "$cause")"
        _ar_is_ver "$fix" || continue                 # no fix covers this cause: the owner decides
        _ar_ver_lt "$v" "$fix" && continue            # the installed version does not have the fix yet
        pv="$(_ar_park_version "$lp" "$lane")"
        if ! _ar_is_ver "$pv"; then
          printf 'notify\t%s\t%s\t-\t%s\t%s parked escalated (%s); %s handles it from %s, but the version that parked it is unreadable — not resumed\n' \
            "$lane" "$lp" "$cause@$v" "$lane" "$cause" "$v" "$fix"
          continue
        fi
        _ar_ver_lt "$pv" "$fix" || continue           # parked by an install that already had the fix
        printf '%s\t%s\t%s\tresume-run\t%s\t%s parked escalated (%s) under %s; %s handles it (fixed in %s)\n' \
          "$AR_KIND_LANE" "$lane" "$lp" "$rid" "$lane" "$cause" "$pv" "$v" "$fix"
      done ;;
    answer)
      now="$(now_s)"
      "$JQ" -r '.lanes[] | select(.state == "answer_pending") | [.lane, .path] | @tsv' <<<"$j" 2>/dev/null \
        | while IFS="$TAB" read -r lane lp; do
          _ar_lane_held "$lane" && continue
          pf="$AR_DIR/$AR_RUN.$lane.answer-pending.json"
          held="$(_ar_epoch "$("$JQ" -r '.held_at // empty' "$pf" 2>/dev/null)")"
          [ -n "$held" ] && [ $((now - held)) -ge "$ANSWER_WAIT" ] || continue
          printf '%s\t%s\t%s\tdeliver-pending\t-\t%s answer held %ss without a relaunch\n' "$AR_KIND_LANE" "$lane" "$lp" "$lane" $((now - held))
        done
      "$JQ" -r '.lanes[] | select(.state == "stalled" and ((.reason // "") | test("--continue")) and ((.questions // []) | length) == 0)
        | [.lane, .path, (.last_launch_utc // "")] | @tsv' <<<"$j" 2>/dev/null \
        | while IFS="$TAB" read -r lane lp last; do
          _ar_lane_held "$lane" && continue
          last="$(_ar_epoch "$last")"; [ -n "$last" ] || last=0
          at=""
          for a in "$lp"/.supervisor/inbox/answers/*.json; do
            [ -f "$a" ] || continue
            [ "$("$JQ" -r '.source // empty' "$a" 2>/dev/null)" = human ] || continue
            v="$(_ar_epoch "$("$JQ" -r '.at // empty' "$a" 2>/dev/null)")"
            [ -n "$v" ] || continue
            { [ -z "$at" ] || [ "$v" -gt "$at" ]; } && at="$v"
          done
          [ -n "$at" ] && [ "$at" -gt "$last" ] && [ $((now - at)) -ge "$ANSWER_WAIT" ] || continue
          printf '%s\t%s\t%s\tcontinue\t-\t%s answered %ss ago and has not run since\n' "$AR_KIND_LANE" "$lane" "$lp" "$lane" $((now - at))
        done ;;
    *) printf 'hold\tunknown trigger %s\n' "$trig" ;;
  esac
}

# _ar_held_act <session_id> — how a lane HELD at launch (held_for_load) is started again: `continue` when it has a
# recorded session, else `launch` (the plain first launch: HELD before it ever started, `--continue` refuses it —
# "no recorded session"; run automate-2026-12-09-005520's L20, 2026-12-15)
_ar_held_act() { if [ -n "${1:-}" ]; then printf 'continue'; else printf 'launch'; fi; }

# _ar_records_load_cleared — lane-wait's way back for ONE lane HELD at launch, once admission would let it through
# (run automate-2026-12-09-005520, 2026-12-15: five coordinator wakes, ~$5.0, and none relaunched L20 —
# one was refused by the host for a `$(…)` argument, the rest read only lane-status, which still showed the reason
# recorded at the HOLD, and the seen ledger then kept the lane from being offered again). The run's gates first (a --parallel run, running, auto_resume not off, no token ceiling);
# a lane held on its own stays held. An open question in another lane does not stop it: this starts a lane, never a
# coordinator, and a lane asks through its own inbox (as hold_released's lane actions). Whether the launch goes through
# is lane-launch's gate alone (_lanes_admission): a launch HELD again stays held_for_load (_ar_act keeps that quiet).
_ar_records_load_cleared() {
  local st v j bad lane lp sid
  [ -n "$AR_LANE" ] || { printf 'hold\tload_cleared needs --lane L<n>\n'; return 0; }
  [ -n "$(_ar_rc_get "$AR_RF" parallel)" ] || { printf 'hold\tnot a --parallel coordinator run\n'; return 0; }
  st="$(_ar_status "$AR_RF")"
  [ "$st" = running ] || { printf 'hold\trun status is %s, not running\n' "${st:-unreadable}"; return 0; }
  v="$(_ar_rc_get "$AR_RF" auto_resume)"
  [ "$v" != off ] || { printf 'hold\tthe owner stopped auto-resume for this run (auto_resume: off)\n'; return 0; }
  [ "$(_ar_cur_get "$AR_RF" pause_reason)" != token_ceiling ] || { printf 'hold\tthe run token ceiling was hit\n'; return 0; }
  _ar_lane_held "$AR_LANE" && { printf 'hold\t%s is held by the owner\n' "$AR_LANE"; return 0; }
  j="$(_ar_lanes_json)"
  "$JQ" -e 'type == "object" and (.lanes | type) == "array"' >/dev/null 2>&1 <<<"$j" \
    || { printf 'hold\tlane status unreadable (fail closed)\n'; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.pause_reason == "token_ceiling") | .lane] | join(" ")' <<<"$j" 2>/dev/null)"
  [ -z "$bad" ] || { printf 'hold\tthe token ceiling was hit (%s)\n' "$bad"; return 0; }
  IFS="$TAB" read -r lane lp sid < <("$JQ" -r --arg l "$AR_LANE" '.lanes[] | select(.lane == $l and .state == "held_for_load")
    | [.lane, .path, (.session_id // "")] | @tsv' <<<"$j" 2>/dev/null | head -n 1)
  [ -n "${lane:-}" ] && [ -n "${lp:-}" ] || { printf 'hold\t%s is not held_for_load\n' "$AR_LANE"; return 0; }
  printf '%s\t%s\t%s\t%s\t-\t%s was held_for_load and admission allows it now\n' "$AR_KIND_LANE" "$lane" "$lp" "$(_ar_held_act "${sid:-}")" "$lane"
}

# _ar_esc_field <rf> <key> — a field of the `- escalation_cause:` line in the run file's ## Current, split on ` | `
# (a check name may hold spaces, so never _ar_cur_get's first-word value); nothing when absent
_ar_esc_field() {
  awk -v k="$2" '/^## / { c = ($0 ~ /^## Current/); next }
    c && /^- escalation_cause: / { n = split($0, a, / \| /)
      for (i = 1; i <= n; i++) { f = a[i]; sub(/^- /, "", f); if (index(f, k ": ") == 1) { print substr(f, length(k) + 3); exit } } }' "$1" 2>/dev/null
}
# _ar_records_checks_settled — the drain-slow-ci way back (run automate-2026-12-17-202218: L1/L2/L4 parked
# `escalated check_pending` because the drain's check wait ran out before the repo's aggregate `ci` started; each
# went green minutes later and the watcher logged `now mergeable`, but the lane stayed escalated). ONE lane, by
# --lane. The run's gates first (a --parallel run, running, auto_resume not off, no token ceiling); a lane held on
# its own, or with a question open, stays. Then the facts, re-read here and never taken from the caller: the lane
# is parked escalated with `escalation_cause: check_pending`, a named check and a hex sha; ONE `gh pr view` reads
# the PR OPEN with that sha as its head (a head that moved never resumes here) and a non-empty rollup whose every
# entry is completed and non-red, the named check present. Anything unreadable ⇒ hold. The action is the lane's own
# resume: its RECONCILE settle re-checks the same facts, runs the drain's next round at that head (a review posted
# there is read; a finding is the drain's to handle) and its GATE writes the park — READY only through the drain.
_ar_records_checks_settled() {
  local st v j bad lane lp rid lrf cause chk sha pr pv h ok
  [ -n "$AR_LANE" ] || { printf 'hold\tchecks_settled needs --lane L<n>\n'; return 0; }
  [ -n "$(_ar_rc_get "$AR_RF" parallel)" ] || { printf 'hold\tnot a --parallel coordinator run\n'; return 0; }
  st="$(_ar_status "$AR_RF")"
  [ "$st" = running ] || { printf 'hold\trun status is %s, not running\n' "${st:-unreadable}"; return 0; }
  v="$(_ar_rc_get "$AR_RF" auto_resume)"
  [ "$v" != off ] || { printf 'hold\tthe owner stopped auto-resume for this run (auto_resume: off)\n'; return 0; }
  [ "$(_ar_cur_get "$AR_RF" pause_reason)" != token_ceiling ] || { printf 'hold\tthe run token ceiling was hit\n'; return 0; }
  _ar_lane_held "$AR_LANE" && { printf 'hold\t%s is held by the owner\n' "$AR_LANE"; return 0; }
  j="$(_ar_lanes_json)"
  "$JQ" -e 'type == "object" and (.lanes | type) == "array"' >/dev/null 2>&1 <<<"$j" \
    || { printf 'hold\tlane status unreadable (fail closed)\n'; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.pause_reason == "token_ceiling") | .lane] | join(" ")' <<<"$j" 2>/dev/null)"
  [ -z "$bad" ] || { printf 'hold\tthe token ceiling was hit (%s)\n' "$bad"; return 0; }
  IFS="$TAB" read -r lane lp rid < <("$JQ" -r --arg l "$AR_LANE" '.lanes[] | select(.lane == $l)
    | select(.state == "escalated" or (.state != "running" and .run_status == "escalated"))
    | select(.state != "awaiting_input" and ((.questions // []) | length) == 0)
    | [.lane, .path, (.run_id // "")] | @tsv' <<<"$j" 2>/dev/null | head -n 1)
  [ -n "${lane:-}" ] && [ -n "${lp:-}" ] && [ -n "${rid:-}" ] \
    || { printf 'hold\t%s is not parked escalated with no open question\n' "$AR_LANE"; return 0; }
  lrf="$lp/.supervisor/automate/$rid.md"
  cause="$(_ar_esc_field "$lrf" escalation_cause)"; cause="${cause%% *}"
  [ "$cause" = check_pending ] || { printf 'hold\t%s escalation_cause is %s, not check_pending\n' "$lane" "${cause:-unreadable}"; return 0; }
  chk="$(_ar_esc_field "$lrf" check)"; sha="$(_ar_esc_field "$lrf" sha)"
  case "$chk" in ''|null) printf 'hold\t%s check_pending names no check\n' "$lane"; return 0 ;; esac
  [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]] || { printf 'hold\t%s check_pending records no sha\n' "$lane"; return 0; }
  pr="$(_ar_cur_get "$lrf" pr)"
  case "$pr" in http://*/pull/*|https://*/pull/*) ;; *) printf 'hold\t%s has no PR on its ## Current\n' "$lane"; return 0 ;; esac
  pv="$("$GH" pr view "$pr" --json state,headRefOid,statusCheckRollup 2>/dev/null </dev/null)"
  [ "$("$JQ" -r '.state // empty' <<<"$pv" 2>/dev/null)" = OPEN ] || { printf 'hold\t%s is not OPEN\n' "$pr"; return 0; }
  h="$("$JQ" -r '.headRefOid // empty' <<<"$pv" 2>/dev/null)"
  [[ "$h" =~ ^[0-9a-f]{40}$ ]] || { printf 'hold\t%s head unreadable\n' "$pr"; return 0; }
  case "$h" in "$sha"*) ;; *) printf 'hold\t%s head moved (%s → %s): not the parked head\n' "$pr" "$sha" "${h:0:12}"; return 0 ;; esac
  # green = checks-rollup.sh's one judgement of the whole rollup (its state table, a superseded rerun attempt left
  # out), nothing ignored here; the named check must be among the entries it judged
  ok="$(checks_rollup_judge "$JQ" "$("$JQ" -c '.statusCheckRollup' <<<"$pv" 2>/dev/null)" '[]' 2>/dev/null \
    | "$JQ" -r --arg c "$chk" 'if .verdict == "green" and ((.judged // []) | index($c)) != null then "yes" else "no" end' 2>/dev/null)"
  [ "$ok" = yes ] || { printf 'hold\t%s: not every check at %s is green yet\n' "$pr" "${sha:0:12}"; return 0; }
  # the record's kind field (`lane`) is an argument: the detail text is the owner-facing part
  printf '%s\t%s\t%s\tresume-run\t%s\t%s parked escalated check_pending (%s) at %s; every check there is green now\n' \
    "$AR_KIND_LANE" "$lane" "$lp" "$rid" "$lane" "$chk" "${sha:0:12}"
}

# _ar_records_network_back — the network way back (automate-followups/41; run automate-2026-12-17-202218, lane L6,
# PR #1253: one `error connecting to api.github.com` on a claim renew ended a healthy drain, and nothing retried it for
# six hours). ONE lane, by --lane; the merge watcher fires it once per `network` park line when a poll reads the PR
# again. checks_settled's gates first (a --parallel run, running, auto_resume not off, no token ceiling, the lane not
# held, no question open). Then the facts, re-read here and never taken from the caller: the lane is parked
# escalated with `escalation_cause: network`, and ONE `gh pr view` answers with the PR OPEN (GitHub is back). The
# BOUND: the lane run file's `network retry <k>: <pr>` Progress lines (RECONCILE writes one per automatic or owner
# re-drain) counted against LOOMWRIGHT_NETWORK_RETRY_MAX (default 3). Under it ⇒ the lane's own resume
# (`lane-launch --resume-run`): its RECONCILE retakes the claim and re-drains one round at that head
# (ns_network_redrain_due) — a head that moved, or a claim held by another, stops there. At it ⇒ ONE notify record
# (latched per lane and park): the owner decides, and the owner's own resume still re-drains.
NET_RETRY_MAX="${LOOMWRIGHT_NETWORK_RETRY_MAX:-3}"
case "$NET_RETRY_MAX" in ''|*[!0-9]*) NET_RETRY_MAX=3 ;; esac
_ar_records_network_back() {
  local st v j bad lane lp rid lrf cause chk pr pv used
  [ -n "$AR_LANE" ] || { printf 'hold\tnetwork_back needs --lane L<n>\n'; return 0; }
  [ -n "$(_ar_rc_get "$AR_RF" parallel)" ] || { printf 'hold\tnot a --parallel coordinator run\n'; return 0; }
  st="$(_ar_status "$AR_RF")"
  [ "$st" = running ] || { printf 'hold\trun status is %s, not running\n' "${st:-unreadable}"; return 0; }
  v="$(_ar_rc_get "$AR_RF" auto_resume)"
  [ "$v" != off ] || { printf 'hold\tthe owner stopped auto-resume for this run (auto_resume: off)\n'; return 0; }
  [ "$(_ar_cur_get "$AR_RF" pause_reason)" != token_ceiling ] || { printf 'hold\tthe run token ceiling was hit\n'; return 0; }
  _ar_lane_held "$AR_LANE" && { printf 'hold\t%s is held by the owner\n' "$AR_LANE"; return 0; }
  j="$(_ar_lanes_json)"
  "$JQ" -e 'type == "object" and (.lanes | type) == "array"' >/dev/null 2>&1 <<<"$j" \
    || { printf 'hold\tlane status unreadable (fail closed)\n'; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.pause_reason == "token_ceiling") | .lane] | join(" ")' <<<"$j" 2>/dev/null)"
  [ -z "$bad" ] || { printf 'hold\tthe token ceiling was hit (%s)\n' "$bad"; return 0; }
  IFS="$TAB" read -r lane lp rid < <("$JQ" -r --arg l "$AR_LANE" '.lanes[] | select(.lane == $l)
    | select(.state == "escalated" or (.state != "running" and .run_status == "escalated"))
    | select(.state != "awaiting_input" and ((.questions // []) | length) == 0)
    | [.lane, .path, (.run_id // "")] | @tsv' <<<"$j" 2>/dev/null | head -n 1)
  [ -n "${lane:-}" ] && [ -n "${lp:-}" ] && [ -n "${rid:-}" ] \
    || { printf 'hold\t%s is not parked escalated with no open question\n' "$AR_LANE"; return 0; }
  lrf="$lp/.supervisor/automate/$rid.md"
  cause="$(_ar_esc_field "$lrf" escalation_cause)"; cause="${cause%% *}"
  [ "$cause" = network ] || { printf 'hold\t%s escalation_cause is %s, not network\n' "$lane" "${cause:-unreadable}"; return 0; }
  chk="$(_ar_esc_field "$lrf" check)"; case "$chk" in ''|null) chk="a GitHub read" ;; esac
  pr="$(_ar_cur_get "$lrf" pr)"
  case "$pr" in http://*/pull/*|https://*/pull/*) ;; *) printf 'hold\t%s has no PR on its ## Current\n' "$lane"; return 0 ;; esac
  pv="$(_ar_pr_view_net "$pr")"
  [ "$("$JQ" -r '.state // empty' <<<"$pv" 2>/dev/null)" = OPEN ] || { printf 'hold\t%s %s\n' "$pr" "$NET_PR_UNREAD"; return 0; }
  used="$(_ar_network_retries "$lrf" "$pr")"
  if [ "$used" -ge "$NET_RETRY_MAX" ]; then
    printf 'notify\t%s\t%s\t-\tnetwork_exhausted@%s\t%s network retries used up (%s of %s) for %s, parked escalated network (%s) — re-drain it by hand: lane-launch %s --resume-run %s\n' \
      "$lane" "$lp" "$(_ar_esc_field "$lrf" error | cksum | cut -d' ' -f1)" "$lane" "$used" "$NET_RETRY_MAX" "$pr" "$chk" "$lane" "$rid"
    return 0
  fi
  printf '%s\t%s\t%s\tresume-run\t%s\t%s parked escalated network (%s); %s reads again — automatic network retry %s of %s\n' \
    "$AR_KIND_LANE" "$lane" "$lp" "$rid" "$lane" "$chk" "$pr" "$((used + 1))" "$NET_RETRY_MAX"
}
# _ar_pr_view_net <pr> — `gh pr view <pr> --json state,headRefOid`, retried after each of AR_NET_RETRY_DELAYS seconds
# (default `5 15 30`) while its error reads as a transient network failure (net-transient.sh), like every other GitHub
# read on the network path: GitHub flapping again seconds after the watcher's poll must not cost the lane its resume.
_ar_pr_view_net() {
  local out err d ef
  ef="$(mktemp "${TMPDIR:-/tmp}/ar-prview.XXXXXX" 2>/dev/null)" || ef=/dev/null
  out="$("$GH" pr view "$1" --json state,headRefOid 2>"$ef" </dev/null)"
  for d in ${AR_NET_RETRY_DELAYS-5 15 30}; do
    [ -n "$out" ] && break
    err="$(cat "$ef" 2>/dev/null)"; net_transient "$err" || break
    sleep "$d"; out="$("$GH" pr view "$1" --json state,headRefOid 2>"$ef" </dev/null)"
  done
  [ "$ef" = /dev/null ] || rm -f "$ef"
  printf '%s' "$out"
}
# _ar_network_retries <lane runfile> <pr> — the `network retry <k>: <pr>` Progress lines (RECONCILE's, one per re-drain)
_ar_network_retries() { net_retry_count "$1" "$2"; }

# _ar_records_released — the hold_released way back (automate-hold.sh release, or the rule's calm period). The run
# hold is already `releasing` or gone (a run still `held` was refused above). Lanes held on their own stay held.
_ar_records_released() {
  local st v j bad lane lp probe par
  par="$(_ar_rc_get "$AR_RF" parallel)"
  st="$(_ar_status "$AR_RF")"
  v="$(_ar_rc_get "$AR_RF" auto_resume)"
  [ "$v" != off ] || { printf 'hold\tthe owner stopped auto-resume for this run (auto_resume: off)\n'; return 0; }
  [ "$(_ar_cur_get "$AR_RF" pause_reason)" != token_ceiling ] || { printf 'hold\tthe run token ceiling was hit\n'; return 0; }
  if [ -z "$par" ]; then
    # a sequential run: only a `load_hold` park comes back (a running one meets no hold at its next start)
    [ "$st" = paused ] && [ "$(_ar_cur_get "$AR_RF" pause_reason)" = load_hold ] \
      || { printf 'hold\tnothing held to bring back (status %s, pause_reason %s)\n' "${st:-unreadable}" "$(_ar_cur_get "$AR_RF" pause_reason)"; return 0; }
    [ -z "$AR_LANE" ] || { printf 'hold\t--lane on a sequential run\n'; return 0; }
    probe="$(bash "$RUN_LOCK" probe --root "$AR_PRIMARY" 2>/dev/null </dev/null | head -n 1)"
    case "$probe" in run_lock_clear) ;; *) printf 'hold\tanother driver is live (%s)\n' "${probe:-run-lock probe unreadable}"; return 0 ;; esac
    printf 'coordinator\t-\t-\tresume\t-\tthe load_hold park was released\n'
    return 0
  fi
  [ "$st" = running ] || { printf 'hold\trun status is %s, not running\n' "${st:-unreadable}"; return 0; }
  j="$(_ar_lanes_json)"
  "$JQ" -e 'type == "object" and (.lanes | type) == "array"' >/dev/null 2>&1 <<<"$j" \
    || { printf 'hold\tlane status unreadable (fail closed)\n'; return 0; }
  bad="$("$JQ" -r '[.lanes[] | select(.pause_reason == "token_ceiling") | .lane] | join(" ")' <<<"$j" 2>/dev/null)"
  [ -z "$bad" ] || { printf 'hold\tthe token ceiling was hit (%s)\n' "$bad"; return 0; }
  "$JQ" -r --arg only "$AR_LANE" '.lanes[] | select($only == "" or .lane == $only)
      | select(.state == "answer_pending" or .state == "held_for_load" or (.state != "running" and .pause_reason == "load_hold"))
      | [.lane, .path, .state, (.run_id // "")] | @tsv' <<<"$j" 2>/dev/null \
    | while IFS="$TAB" read -r lane lp st rid; do
      [ -n "$AR_LANE" ] || ! _ar_lane_held "$lane" || continue
      if [ "$st" = answer_pending ]; then printf '%s\t%s\t%s\tdeliver-pending\t-\t%s answer kept while held\n' "$AR_KIND_LANE" "$lane" "$lp" "$lane"
      elif [ "$st" = held_for_load ]; then printf '%s\t%s\t%s\tcontinue\t-\t%s was held_for_load\n' "$AR_KIND_LANE" "$lane" "$lp" "$lane"
      else printf '%s\t%s\t%s\tresume-run\t%s\t%s parked load_hold\n' "$AR_KIND_LANE" "$lane" "$lp" "$rid" "$lane"; fi
    done
  [ -z "$AR_LANE" ] || return 0
  probe="$(bash "$RUN_LOCK" probe --root "$AR_PRIMARY" 2>/dev/null </dev/null | head -n 1)"
  case "$probe" in
    run_lock_clear) printf 'coordinator\t-\t-\tresume\t-\tthe run hold was released and no driver is live\n' ;;
    *) printf 'note\t-\t-\t-\t-\tthe coordinator is live (%s): it meets the released hold at its next start\n' "${probe:-run-lock probe unreadable}" ;;
  esac
}

# ---- the claim ----------------------------------------------------------------------------------
_ar_pid_start() { env TZ=UTC0 LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | sed 's/^ *//; s/ *$//'; }
_ar_claim_file() { printf '%s' "$AR_DIR/$AR_RUN.auto-resume.claim"; }
_ar_claim_field() { awk -F'\t' -v k="$1" '$1 == k { print $2; exit }' "$(_ar_claim_file)" 2>/dev/null; }
# _ar_claim_live — 0 when the claim's holder runs (same pid, same start time)
_ar_claim_live() {
  local p s g; p="$(_ar_claim_field pid)"; s="$(_ar_claim_field pid_start)"; g="$(_ar_claim_field grace_until)"
  # a handed-over claim stays live for the grace window even when the launcher already exited: a host launcher
  # returns at once, and the started coordinator takes the run lock only a little later
  case "$g" in ''|*[!0-9]*) ;; *) [ "$(now_s)" -lt "$g" ] && return 0 ;; esac
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  kill -0 "$p" 2>/dev/null || return 1
  [ -z "$s" ] || [ "$(_ar_pid_start "$p")" = "$s" ]
}
_ar_claim_write() {   # <pid> <trigger> — O_EXCL; 1 when the file exists
  ( set -C; printf 'pid\t%s\npid_start\t%s\ntrigger\t%s\nsince\t%s\n' "$1" "$(_ar_pid_start "$1")" "$2" "$(now_utc)" > "$(_ar_claim_file)" ) 2>/dev/null
}
# _ar_claim <trigger> — 0 claimed; 1 held (prints why)
_ar_claim() {
  local cf g; cf="$(_ar_claim_file)"; g="$cf.reclaim"
  _ar_claim_write "$$" "$1" && return 0
  if _ar_claim_live; then
    echo "auto-resume: held — claimed by pid $(_ar_claim_field pid) ($(_ar_claim_field trigger), since $(_ar_claim_field since))"; return 1
  fi
  # a dead holder: reclaim under a second O_EXCL guard (a guard older than 60s is a crashed reclaimer's)
  if [ -f "$g" ] && [ $(( $(now_s) - $(stat -c %Y "$g" 2>/dev/null || stat -f %m "$g" 2>/dev/null || now_s) )) -gt 60 ]; then rm -f "$g"; fi
  if ! ( set -C; : > "$g" ) 2>/dev/null; then echo "auto-resume: held — another resumer is reclaiming the claim"; return 1; fi
  if _ar_claim_live; then rm -f "$g"; echo "auto-resume: held — claimed by pid $(_ar_claim_field pid)"; return 1; fi
  rm -f "$cf"
  if _ar_claim_write "$$" "$1"; then rm -f "$g"; return 0; fi
  rm -f "$g"; echo "auto-resume: held — claim taken by another resumer"; return 1
}
_ar_claim_release() { [ "$(_ar_claim_field pid)" = "$$" ] && rm -f "$(_ar_claim_file)"; return 0; }
CLAIM_GRACE="${LOOMWRIGHT_AUTO_RESUME_CLAIM_GRACE:-300}"; case "$CLAIM_GRACE" in ''|*[!0-9]*) CLAIM_GRACE=300 ;; esac
_ar_claim_handover() {   # <pid> — the claim now names the spawned coordinator (+ the grace window)
  local cf tmp; cf="$(_ar_claim_file)"; tmp="$cf.tmp.$$"
  printf 'pid\t%s\npid_start\t%s\ntrigger\t%s\nsince\t%s\ngrace_until\t%s\n' "$1" "$(_ar_pid_start "$1")" \
    "$(_ar_claim_field trigger)" "$(now_utc)" "$(( $(now_s) + CLAIM_GRACE ))" > "$tmp" && mv -f "$tmp" "$cf"
}

# ---- actions ------------------------------------------------------------------------------------
_ar_owner_cmd() { printf 'auto-resume %s of run %s (started by the owner)' "$1" "$AR_RUN"; }
# _ar_spawn_coordinator <trigger> — prints the spawned pid; 1 when nothing started. `--strict-mcp-config`, as in
# automate-lanes.d/launch.sh: no coordinator step uses an MCP server (AR_ALLOWED_TOOLS names none), and every connector
# loaded is paid for on each call of each wake. No `--setting-sources`: the project's own settings keep loading.
_ar_spawn_coordinator() {
  local prompt="/loomwright:automate --resume $AR_RUN" log="$AR_DIR/$AR_RUN.auto-resume.log" pid
  if [ -n "${LOOMWRIGHT_AUTO_RESUME_LAUNCHER:-}" ]; then
    nohup "$LOOMWRIGHT_AUTO_RESUME_LAUNCHER" "$AR_PRIMARY" "$AR_RUN" "$prompt" "$1" </dev/null >>"$log" 2>&1 &
    pid=$!
  else
    command -v claude >/dev/null 2>&1 || return 1
    ( cd "$AR_PRIMARY" || exit 1
      exec env -u CLAUDECODE -u CLAUDE_PID -u LOOMWRIGHT_HOLDER_PID -u LOOMWRIGHT_RUN_LOCK_SESSION_ID -u LOOMWRIGHT_PHASE_DIR \
        LOOMWRIGHT_UNATTENDED=automate LOOMWRIGHT_RUN_ID="$AR_RUN" LOOMWRIGHT_AUTO_RESUME_TRIGGER="$1" \
        CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 nohup claude -p "$prompt" --output-format stream-json --verbose --strict-mcp-config \
        --permission-mode acceptEdits --allowedTools "$AR_ALLOWED_TOOLS" --disallowedTools "$AR_DISALLOWED_FIXED" \
        --plugin-dir "$(cd "$HERE/.." && pwd -P)" --append-system-prompt "$AR_SYS" ) </dev/null >>"$log" 2>&1 &
    pid=$!
  fi
  sleep 0.2
  kill -0 "$pid" 2>/dev/null || [ -n "${LOOMWRIGHT_AUTO_RESUME_LAUNCHER:-}" ] || return 1
  printf '%s' "$pid"
}
# _ar_deliver_repeat <lane> <exit> <reason> — 0 when this refusal is the last one already recorded for the lane's kept
# answer (every scan tries the delivery again). One `deliver-pending<TAB><lane><TAB><key>` line per change in the notified
# latch; the key is the kept answer's question, the exit code and the reason with its numbers out (a load figure moves).
# Exit 0 writes `-`, so a refusal after a delivery is new. A latch that cannot be written repeats, never hides.
_ar_deliver_repeat() {
  local latch="$AR_DIR/$AR_RUN.auto-resume-notified" key=- last
  last="$(awk -F'\t' -v l="$1" '$1 == "deliver-pending" && $2 == l { k = $3 } END { print k }' "$latch" 2>/dev/null)"
  [ "$2" = 0 ] || key="$("$JQ" -r '.tool_use_id // "?"' "$AR_DIR/$AR_RUN.$1.answer-pending.json" 2>/dev/null | tr -cd 'A-Za-z0-9_-') $2 $(printf '%s' "$3" | sed 's/[0-9][0-9.]*/N/g' | tr '\t' ' ')"
  [ "$key" != "$last" ] || return 0
  [ "$key" = - ] && [ -z "$last" ] || printf 'deliver-pending\t%s\t%s\n' "$1" "$key" >> "$latch" 2>/dev/null
  return 1
}
# _ar_act <trigger> <record> — runs ONE action, records it, prints its outcome line
_ar_act() {
  local trig="$1" kind lane lp act arg detail out rc pid cmd
  IFS="$TAB" read -r kind lane lp act arg detail <<<"$2"
  cmd="$(_ar_owner_cmd "$trig")"
  case "$kind" in
    coordinator)
      if pid="$(_ar_spawn_coordinator "$trig")"; then
        _ar_claim_handover "$pid"; AR_KEEP_CLAIM=1
        _ar_progress "$trig — $detail — resumed the coordinator (pid $pid): /loomwright:automate --resume $AR_RUN"
        _ar_notify "/automate run $AR_RUN resumed automatically ($trig: $detail)"
        echo "auto-resume: $trig — resumed the coordinator (pid $pid) — $detail"
      else
        _ar_progress "$trig — $detail — FAILED to start the coordinator; run /automate --resume $AR_RUN"
        _ar_notify "/automate run $AR_RUN could not be resumed automatically ($trig): start it with /automate --resume $AR_RUN"
        echo "auto-resume: $trig — FAILED to start the coordinator — $detail"
      fi ;;
    lane)
      case "$act" in
        resume-run) out="$(bash "$LANES" lane-launch "$lp" --owner-command "$cmd" --resume-run "$arg" 2>&1 </dev/null)"; rc=$? ;;
        continue) out="$(bash "$LANES" lane-launch "$lp" --owner-command "$cmd" --continue 2>&1 </dev/null)"; rc=$? ;;
        launch) out="$(bash "$LANES" lane-launch "$lp" --owner-command "$cmd" 2>&1 </dev/null)"; rc=$? ;;
        deliver-pending) out="$(bash "$LANES" lane-answer "$lp" --deliver-pending --owner-command "$cmd" 2>&1 </dev/null)"; rc=$? ;;
        *) out="unknown action $act"; rc=1 ;;
      esac
      # a refused delivery ends with `pending answer kept … not delivered`: its reason is the line before
      [ "$act:$rc" = deliver-pending:0 ] || out="$(printf '%s\n' "$out" | sed '/pending answer kept for .* not delivered$/{ 1!d; }')"
      out="$(printf '%s\n' "$out" | sed '/^$/d' | tail -n 1 | cut -c1-300)"
      # load_cleared: a launch HELD again (exit 4) is a non-event — the lane stays held_for_load, as it was, and
      # lane-wait tries again after its backoff. No Progress line and no notification, or a load that hovers at the bar
      # would write one of each per attempt.
      if [ "$trig" = load_cleared ] && [ "$rc" = 4 ]; then
        echo "auto-resume: $trig — $lane $act (exit $rc) — HELD again, kept held_for_load"; return 0
      fi
      if [ "$act" = deliver-pending ] && _ar_deliver_repeat "$lane" "$rc" "$out" && [ "$rc" != 0 ] && [ "$trig" != hold_released ]; then
        echo "auto-resume: $trig — $lane $act (exit $rc) — refused again for the same reason, already recorded"; return 0
      fi
      _ar_progress "$trig — $detail — $act: ${out:-no output} (exit $rc)"
      [ "$rc" = 0 ] || _ar_notify "/automate run $AR_RUN: $lane was not resumed automatically ($trig, exit $rc): ${out:-no output}"
      echo "auto-resume: $trig — $lane $act (exit $rc) — $detail" ;;
    notify)
      # once per (lane, cause@installed): the latch keeps a scan per session start from repeating it
      local latch="$AR_DIR/$AR_RUN.auto-resume-notified" key="$lane$TAB$arg"
      grep -qxF "$key" "$latch" 2>/dev/null && return 0
      printf '%s\n' "$key" >> "$latch" 2>/dev/null
      _ar_progress "held — $trig: $detail"
      _ar_notify "/automate run $AR_RUN: $detail — the owner decides"
      echo "auto-resume: notify — $detail" ;;
  esac
}

# ---- subcommands --------------------------------------------------------------------------------
_ar_parse() {   # sets AR_TRIG, AR_PR, AR_INSTALLED, AR_DELAY from the remaining args
  AR_TRIG=""; AR_DELAY=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --trigger) AR_TRIG="${2:-}"; shift 2 ;;
      --pr) AR_PR="${2:-}"; shift 2 ;;
      --installed) AR_INSTALLED="${2:-}"; shift 2 ;;
      --lane) AR_LANE="${2:-}"; case "$AR_LANE" in L[0-9]|L[0-9][0-9]) ;; *) echo "auto-resume: --lane needs L<n>" >&2; return 1 ;; esac; shift 2 ;;
      --delay) AR_DELAY="${2:-0}"; case "$AR_DELAY" in ''|*[!0-9]*) AR_DELAY=0 ;; esac; shift 2 ;;
      *) echo "auto-resume: unknown argument '$1'" >&2; return 1 ;;
    esac
  done
  case "$AR_TRIG" in wave_closed|queue_added|parallel_raised|install|answer|hold_released|load_cleared|checks_settled|network_back) ;; *) echo "auto-resume: --trigger wave_closed|queue_added|parallel_raised|install|answer|hold_released|load_cleared|checks_settled|network_back is required" >&2; return 1 ;; esac
  [ -z "$AR_LANE" ] || [ "$AR_TRIG" = hold_released ] || [ "$AR_TRIG" = load_cleared ] || [ "$AR_TRIG" = checks_settled ] || [ "$AR_TRIG" = network_back ] || { echo "auto-resume: --lane is for --trigger hold_released, load_cleared, checks_settled or network_back" >&2; return 1; }
  [ -n "$AR_LANE" ] || { [ "$AR_TRIG" != load_cleared ] && [ "$AR_TRIG" != checks_settled ] && [ "$AR_TRIG" != network_back ]; } || { echo "auto-resume: --trigger $AR_TRIG needs --lane L<n>" >&2; return 1; }
}

ar_decide() {
  local rf="${1:-}"; shift || true
  _ar_parse "$@" || return 2
  _ar_ctx "$rf" || { echo "hold — not a run file: ${rf:-<none>}"; return 0; }
  local recs; recs="$(_ar_records "$AR_TRIG")"
  if [ -z "$recs" ]; then echo "hold — nothing to resume ($AR_TRIG)"; return 0; fi
  printf '%s\n' "$recs" | while IFS="$TAB" read -r kind lane lp act arg detail; do
    case "$kind" in
      hold) echo "hold — $lane" ;;
      coordinator) echo "resume coordinator — $detail" ;;
      lane) echo "resume $lane $act — $detail" ;;
      notify) echo "notify — $detail" ;;
      note) echo "note — $detail" ;;
    esac
  done
}

AR_KEEP_CLAIM=0
ar_fire() {
  local rf="${1:-}"; shift || true
  _ar_parse "$@" || return 0
  [ "$AR_DELAY" -gt 0 ] && sleep "$AR_DELAY"
  _ar_ctx "$rf" || { echo "auto-resume: held — not a run file: ${rf:-<none>}"; return 0; }
  _ar_claim "$AR_TRIG" || return 0
  trap '[ "$AR_KEEP_CLAIM" = 1 ] || _ar_claim_release' EXIT
  local recs rec n=0
  recs="$(_ar_records "$AR_TRIG")"
  if [ -z "$recs" ]; then echo "auto-resume: held — nothing to resume ($AR_TRIG)"; return 0; fi
  while IFS= read -r rec; do
    [ -n "$rec" ] || continue
    case "$rec" in
      "hold$TAB"*)
        echo "auto-resume: held — ${rec#hold$TAB}"
        # a wave close is a one-shot event: say on the run file why the next wave did not start
        [ "$AR_TRIG" = wave_closed ] && _ar_progress "held — wave_closed (${AR_PR:-no PR}): ${rec#hold$TAB}"
        [ "$AR_TRIG" = queue_added ] && _ar_progress "held — queue_added: ${rec#hold$TAB}"
        [ "$AR_TRIG" = parallel_raised ] && _ar_progress "held — parallel_raised: ${rec#hold$TAB}"
        return 0 ;;
    esac
    case "$rec" in "note$TAB"*) echo "auto-resume: ${rec##*$TAB}"; _ar_progress "$AR_TRIG — ${rec##*$TAB}"; continue ;; esac
    _ar_act "$AR_TRIG" "$rec"; n=$((n + 1))
  done <<<"$recs"
  return 0
}

ar_scan() {
  local root="" detach=0 inst="" f rf
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --root) root="${2:-}"; shift 2 ;;
      --installed) inst="${2:-}"; shift 2 ;;
      --detach) detach=1; shift ;;
      *) echo "auto-resume: scan: unknown argument '$1'" >&2; return 2 ;;
    esac
  done
  if [ "$detach" = 1 ]; then
    [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ] || return 0
    # host mode: a hook never writes the session's repo (docs/HOOKS.md §"Host mode": skips) — the host scans
    [ "${LOOMWRIGHT_HOST_MODE:-}" != 1 ] || return 0
    local -a a=(scan); [ -n "$root" ] && a+=(--root "$root"); [ -n "$inst" ] && a+=(--installed "$inst")
    nohup bash "$SELF" "${a[@]}" </dev/null >/dev/null 2>&1 &
    return 0
  fi
  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$root" ] && [ -d "$root/.supervisor/automate" ] || return 0
  [ ! -f "$root/.supervisor/lane.json" ] || return 0          # a lane clone resumes nothing
  for f in "$root"/.supervisor/automate/*.lanes; do
    [ -f "$f" ] || continue
    rf="${f%.lanes}.md"
    [ -f "$rf" ] && [ "$(_ar_status "$rf")" = running ] || continue
    if [ -n "$inst" ]; then bash "$SELF" fire "$rf" --trigger install --installed "$inst" </dev/null
    else bash "$SELF" fire "$rf" --trigger install </dev/null; fi
    bash "$SELF" fire "$rf" --trigger answer </dev/null
  done
  return 0
}

ar_set() {
  local rf="${1:-}" key="${2:-}" val="${3:-}"
  case "$key" in pause_after_wave|auto_resume) ;; *) echo "auto-resume: set: key must be pause_after_wave or auto_resume" >&2; return 2 ;; esac
  case "$val" in on|off) ;; *) echo "auto-resume: set: value must be on or off" >&2; return 2 ;; esac
  _ar_ctx "$rf" || { echo "auto-resume: set: refused — not a run file: ${rf:-<none>}" >&2; return 1; }
  _ar_rc_set "$AR_RF" "$key" "$val" || { echo "auto-resume: set: refused — cannot rewrite $AR_RF" >&2; return 1; }
  _ar_progress "$key set to $val"
  echo "auto-resume: $key: $val"
}

# ---- the wave watcher ---------------------------------------------------------------------------
AR_WW_MARKER=""
# removes the marker only while it still names THIS watcher (a replacing watcher owns it then)
_ar_ww_cleanup() {
  [ -n "$AR_WW_MARKER" ] && [ "$(awk -F'\t' '$1 == "pid" { print $2 }' "$AR_WW_MARKER" 2>/dev/null)" = "$$" ] && rm -f "$AR_WW_MARKER"
  return 0
}
ar_watch_wave() {
  local rf="${1:-}" pr="${2:-}" marker opid opr interval max start state
  [ -n "$pr" ] && _ar_ctx "$rf" || { echo "auto-resume: watch-wave: usage: watch-wave <parent_runfile> <wave_pr_url>"; return 0; }
  marker="$AR_DIR/$AR_RUN.wave-watch"
  if [ -f "$marker" ]; then
    opid="$(awk -F'\t' '$1 == "pid" { print $2 }' "$marker")"; opr="$(awk -F'\t' '$1 == "pr_url" { print $2 }' "$marker")"
    if [ -n "$opid" ] && kill -0 "$opid" 2>/dev/null && grep -q 'automate-auto-resume.sh watch-wave' < <(ps -ww -p "$opid" -o command= 2>/dev/null); then
      if [ "$opr" = "$pr" ]; then echo "auto-resume: already watching $pr (pid $opid)"; return 0; fi
      kill -TERM "$opid" 2>/dev/null; sleep 0.5
    fi
    rm -f "$marker"
  fi
  ( set -C; printf 'pid\t%s\npr_url\t%s\nstarted\t%s\n' "$$" "$pr" "$(now_utc)" > "$marker" ) 2>/dev/null \
    || { echo "auto-resume: already watching (marker $marker)"; return 0; }
  AR_WW_MARKER="$marker"
  trap _ar_ww_cleanup EXIT
  trap 'exit 0' TERM INT HUP
  interval="${LOOMWRIGHT_AUTO_RESUME_WAVE_INTERVAL:-60}"; case "$interval" in ''|*[!0-9]*) interval=60 ;; esac
  max="${LOOMWRIGHT_AUTO_RESUME_WAVE_MAX_S:-604800}"; case "$max" in ''|*[!0-9]*) max=604800 ;; esac
  start="$(now_s)"
  echo "auto-resume: watching wave PR $pr (pid $$)"
  while [ $(( $(now_s) - start )) -lt "$max" ]; do
    state="$("$GH" pr view "$pr" --json state --jq .state 2>/dev/null </dev/null)"
    case "$state" in
      MERGED) bash "$SELF" fire "$AR_RF" --trigger wave_closed --pr "$pr" </dev/null; return 0 ;;
      CLOSED) _ar_progress "wave PR $pr closed unmerged — the run is not resumed"; echo "auto-resume: $pr closed unmerged"; return 0 ;;
    esac
    sleep "$interval" & wait $! 2>/dev/null
  done
  _ar_progress "stopped watching wave PR $pr after ${max}s — run /automate --resume $AR_RUN after it merges"
  return 0
}

ar_arm_wave_watch() {
  local rf="${1:-}" pr="${2:-}" pid
  [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ] || { echo "auto-resume: wave watch not armed (LOOMWRIGHT_AUTO_RESUME_ARM=0)"; return 0; }
  _ar_ctx "$rf" && [ -n "$pr" ] || { echo "auto-resume: wave watch not armed (usage: arm-wave-watch <parent_runfile> <wave_pr_url>)"; return 0; }
  nohup env -u CLAUDECODE -u CLAUDE_PID bash "$SELF" watch-wave "$AR_RF" "$pr" </dev/null >>"$AR_DIR/$AR_RUN.wave-watch.log" 2>&1 &
  pid=$!
  echo "auto-resume: watching wave PR $pr (pid $pid) — the run resumes into the next wave when it merges"
}

ar_arm_answer() {
  local rf="${1:-}"
  [ "${LOOMWRIGHT_AUTO_RESUME_ARM:-1}" != 0 ] || return 0
  _ar_ctx "$rf" || return 0
  nohup env -u CLAUDECODE -u CLAUDE_PID bash "$SELF" fire "$AR_RF" --trigger answer --delay "$((ANSWER_WAIT + 5))" \
    </dev/null >>"$AR_DIR/$AR_RUN.auto-resume.log" 2>&1 &
  return 0
}

case "${1:-}" in
  decide) shift; ar_decide "$@" ;;
  fire) shift; ar_fire "$@" ;;
  scan) shift; ar_scan "$@" ;;
  set) shift; ar_set "$@" ;;
  watch-wave) shift; ar_watch_wave "$@" ;;
  arm-wave-watch) shift; ar_arm_wave_watch "$@" ;;
  arm-answer) shift; ar_arm_answer "$@" ;;
  -h|--help|help) awk 'NR >= 2 && /^#/ { sub(/^# ?/, ""); print; next } NR >= 2 { exit }' "$SELF" ;;
  *) echo "usage: automate-auto-resume.sh decide|fire|scan|set|watch-wave|arm-wave-watch|arm-answer … (--help)" >&2; exit 2 ;;
esac
exit $?
