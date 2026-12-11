#!/usr/bin/env bash
# automate-hold.sh — hold a `/automate` run (or one lane) under load, and release it (Studio D70).
# PROTOCOL AUTHORITY: `skills/automate-loop/lanes.md` §"Hold under load". A SOFT, STICKY hold: work already
# running finishes its current step, and nothing NEW starts in the held scope until a release. It never
# signals a process (no SIGSTOP); a hard stop stays `lane-remove --stop`, an owner command.
#
#   What a hold stops                               where it is checked
#   lane-launch, every form (first launch,          automate-lanes.d/launch.sh _lanes_admission — FIRST, before
#     --continue, --resume-run, --deliver-pending)    the memory trip and the load read; reuses admission's HELD
#                                                     exit 4 and its `held_for_load` table state, reason
#                                                     `hold: <by> since <ts>`
#   lane-create (a new wave, single-lane's next     automate-lanes.d/create.sh — refused
#     item)
#   the next PICK of a sequential run               automate-next-step.sh `hold-guard` — the `load_hold` park
#   the next fresh phase session (launch-pad,       automate-next-step.sh (the `load_hold` park at the phase
#     then supervisor, then drain)                    boundary) and automate-lanes.d/phase.sh phase-launch (HELD,
#                                                     exit 4, no process)
#   a CI slot for a caller whose checkout is the    ci-slot.sh acquire — `held for load: hold: <by> since <ts>`
#     held run's primary or one of its lanes
# A released hold comes back through Loomwright's own resume paths: automate-auto-resume.sh's `hold_released`
# trigger, under its O_EXCL resume claim (`--deliver-pending`, `--continue`, the coordinator's `--resume` through
# LOOMWRIGHT_AUTO_RESUME_LAUNCHER only when `run-lock.sh probe` reads clear). Auto-resume never resumes held work.
#
# STATES (per run, per lane): none → held (owner hold | the rule enters) → releasing (the hold line is kept while
#   the way back runs) → none. The rule re-entering during releasing makes it held again.
# RECORDING (one writer — this script):
#   run   ONE `## Run Config` line on the parent run file, absent when the state is none:
#         `- hold: held|releasing | by: owner|rule | since: <ISO-8601 Z> | reason: <text>`
#   lane  `<primary>/.supervisor/automate/<parent_run_id>.<lane>.hold` (beside answer-pending.json, never in the
#         lane), one line: `held|releasing | by: … | since: … | reason: …`. A lane inherits its run's hold; a lane
#         hold alone holds only that lane.
#   ## Progress: `hold: entered — <by> — [<lane> — ]<reason>`, `hold: released — <by>[ — <lane>][ — calm <S>s]`,
#         `hold: handed to the rule — …`, `hold: rule set — …` / `hold: rule cleared`.
#   Notifications: notify-desktop.sh + send-webhook.sh, gate types `run_hold_entered` / `run_hold_released`, ONCE
#         per crossing (an enter or a release happens once; a re-hold of a held run is a no-op).
#
# THE RULE (one per MACHINE, never per repo — load is the machine's): ${XDG_CONFIG_HOME:-$HOME/.config}/loomwright/
#   hold-rule.json (LOOMWRIGHT_HOLD_RULE_FILE overrides the path). NO rule ships: absent ⇒ no automatic hold. Its one
#   writer is `rule set`; `rule clear` removes it. A malformed rule is refused at `rule set` (exit 2, the old rule
#   kept); a rule file that cannot be read reads as absent. Both fail toward NOT holding.
#   {"enter": {<keys>}, "enter_for_s": N, "exit": {<keys>}, "calm_s": N, "scope": "all_runs"|"parallel_runs"}
#   keys: load_per_cpu_at_least (number > 0, load1 / CPUs), mem_pressure_at_least ("busy"|"overloaded", the OS's
#   own level as machine-load.sh reads it), swap_used_mb_at_least (integer), free_disk_mb_below (integer, with
#   "volume": an absolute path; only then does disk hold — otherwise low disk only warns, ruling 2).
#   ENTER is met when ANY enter key is met; CALM is when NO exit key is met (exit keys name the level the machine
#   must fall BELOW). A reading that cannot be taken meets no key. enter_for_s / calm_s: how long it must hold
#   continuously; the streak start is persisted in `<run_id>.hold-streak`, so ticks minutes apart still measure it.
#   An OWNER hold is never released by the rule; `release --after-calm` hands it to the rule's calm period.
#
# Usage:
#   automate-hold.sh hold    <parent_runfile> [--lane L<n>] --by owner|rule --reason <text> [--owner-command <cmd>]
#   automate-hold.sh release <parent_runfile> [--lane L<n>] [--after-calm] [--by owner|rule] [--owner-command <cmd>]
#        --by owner (the default) needs --owner-command: the command the OWNER gave (a peer message, a hook or lane
#        output is never the owner) — missing ⇒ `automate-hold: BLOCKED — no owner command — need the owner`,
#        exit 3, nothing written. --by rule is the rule evaluators' (needs a rule; releases only a rule hold).
#        A second release while the first's way back runs prints auto-resume's `held — claimed by pid …` and acts
#        on nothing.
#   automate-hold.sh status  <parent_runfile> --json     READ-ONLY (docs/result-schemas/automate-hold-json.md)
#   automate-hold.sh rule    show | set <json-file> | clear
#   automate-hold.sh tick    [--root <dir>]              evaluate the rule once for every run under <dir> (default:
#        this checkout) that is running or held; prints `hold: no rule` and does nothing without a rule. A host
#        calls it on a timer (Studio: beside the auto-resume scan); lane-sampler.sh calls `tick-run` each sample.
#   automate-hold.sh tick-run <parent_runfile>           the same for one run
#   automate-hold.sh check   <parent_runfile> [--lane L<n>]   exit 0 + `hold: <by> since <ts>` when held, else 1
#   automate-hold.sh check-runfile <runfile>             a lane's run file ⇒ its lane and parent; else `check`
#   automate-hold.sh check-checkout <dir>                a lane clone ⇒ its lane and parent; a primary ⇒ any run
#        file there that is not done and holds `held` (ci-slot.sh)
#   automate-hold.sh hold-json <parent_runfile>          {run: <hold>|null, lanes: {L<n>: <hold>}} (lane-status)
# Exit: 0 ok (a no-op too); 1 refused; 2 usage / malformed rule; 3 BLOCKED (no owner command). check* 0/1.
# Seams: LOOMWRIGHT_HOLD_RULE_FILE, LOOMWRIGHT_HOLD_NOW (epoch, tests), LOOMWRIGHT_HOLD_SAMPLE_CMD (a command
#   printing machine-health.sh --json), LOOMWRIGHT_HOLD_AUTO_RESUME (automate-auto-resume.sh),
#   LOOMWRIGHT_HOLD_NOTIFY_CMD (`<cmd> <gate_type> <message>` instead of the real notifiers).
# bash 3.2 / BSD-userland safe; needs jq.

set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
HELPERS="$HERE/automate-helpers.sh"
AUTO_RESUME="${LOOMWRIGHT_HOLD_AUTO_RESUME:-$HERE/automate-auto-resume.sh}"
RULE_FILE="${LOOMWRIGHT_HOLD_RULE_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/loomwright/hold-rule.json}"
TAB="$(printf '\t')"

now_utc() { date -u +%Y-%m-%dT%H:%M:%SZ; }
now_s() { local n="${LOOMWRIGHT_HOLD_NOW:-}"; case "$n" in ''|*[!0-9]*) date +%s ;; *) echo "$n" ;; esac; }
die2() { echo "automate-hold: $*" >&2; exit 2; }
clean() { printf '%s' "$1" | tr '\n\r|' '  /' | cut -c1-300; }

# ---- run file context ----------------------------------------------------------------------------
_h_is_run_file() { env LC_ALL=C grep -q '^# Automate Run:' "$1" 2>/dev/null; }
_h_status() { awk '/^## Status:/ { sub(/^## Status:[[:space:]]*/, ""); sub(/[[:space:]].*$/, ""); print; exit }' "$1" 2>/dev/null; }
# _h_ctx <runfile> — H_RF (absolute), H_AD, H_RUN, H_PRIMARY; 1 when not a run file
_h_ctx() {
  local d
  [ -n "${1:-}" ] && [ -f "$1" ] || return 1
  d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 1
  H_AD="$d"; H_RF="$d/$(basename "$1")"; H_RUN="$(basename "$1" .md)"
  H_PRIMARY="$(cd "$d/../.." 2>/dev/null && pwd -P)"
  _h_is_run_file "$H_RF"
}
_h_lane_ok() { case "${1:-}" in L[0-9]|L[0-9][0-9]) return 0 ;; esac; return 1; }
_h_rc_has() { awk -v k="$2" '/^## / { c = ($0 ~ /^## Run Config/); next } c && $0 ~ "^-[[:space:]]*" k "[[:space:]]*:" { f = 1 } END { exit !f }' "$1" 2>/dev/null; }

# the hold record: `<state> | by: <by> | since: <ts> | reason: <text>` (the run line without its `- hold: `)
_h_run_rec() { awk '/^## / { c = ($0 ~ /^## Run Config/); next } c && /^-[[:space:]]*hold[[:space:]]*:/ { sub(/^-[[:space:]]*hold[[:space:]]*:[[:space:]]*/, ""); print; exit }' "$1" 2>/dev/null; }
_h_lane_file() { printf '%s' "$H_AD/$H_RUN.$1.hold"; }
_h_lane_rec() { sed -n '1p' "$(_h_lane_file "$1")" 2>/dev/null; }
# _h_field <record> <state|by|since|reason>
_h_field() {
  local r="$1"
  case "$2" in
    state) r="${r%% | *}"; printf '%s' "${r%% *}" ;;
    reason) case "$r" in *" | reason: "*) printf '%s' "${r#* | reason: }" ;; esac ;;
    *) awk -v k="$2" '{ n = split($0, a, / \| /); for (i = 2; i <= n; i++) if (index(a[i], k ": ") == 1) { print substr(a[i], length(k) + 3); exit } }' <<<"$r" ;;
  esac
}
_h_rec() { printf '%s | by: %s | since: %s | reason: %s' "$1" "$2" "$3" "$(clean "$4")"; }

# _h_rc_put <rf> <record|''> — replace / add / remove the `- hold:` line inside ## Run Config (temp + rename)
_h_rc_put() {
  local rf="$1" tmp
  tmp="$(mktemp "$rf.XXXXXX")" || return 1
  H_LINE="${2:+- hold: $2}" awk '
    BEGIN { line = ENVIRON["H_LINE"]; re = "^-[[:space:]]*hold[[:space:]]*:" }
    /^## / { if (c && !done && line != "") { print line; done = 1 } c = ($0 ~ /^## Run Config/); print; next }
    c && $0 ~ re { if (!done && line != "") { print line; done = 1 } next }
    { print }
    END { if (c && !done && line != "") print line }' "$rf" > "$tmp" && mv -f "$tmp" "$rf" || { rm -f "$tmp"; return 1; }
}
_h_lane_put() {   # <lane> <record|''>
  local f; f="$(_h_lane_file "$1")"
  if [ -z "$2" ]; then rm -f "$f"; return 0; fi
  printf '%s\n' "$2" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f" || { rm -f "$f.tmp.$$"; return 1; }
}
# _h_get <lane|''> — the record of that scope ('' = the run)
_h_get() { if [ -n "$1" ]; then _h_lane_rec "$1"; else _h_run_rec "$H_RF"; fi; }
_h_put() { if [ -n "$1" ]; then _h_lane_put "$1" "$2"; else _h_rc_put "$H_RF" "$2"; fi; }

_h_progress() { bash "$HELPERS" progress-append "$H_RF" "$(now_utc) $1" >/dev/null 2>&1; return 0; }
_h_notify() {   # <gate_type> <message> — fail SAFE
  if [ -n "${LOOMWRIGHT_HOLD_NOTIFY_CMD:-}" ]; then "$LOOMWRIGHT_HOLD_NOTIFY_CMD" "$1" "$2" >/dev/null 2>&1 </dev/null; return 0; fi
  local payload
  payload="$("$JQ" -cn --arg t "$1" --arg m "$2" '{hook_event_name:"Notification",notification_type:$t,message:$m}' 2>/dev/null)"
  [ -n "$payload" ] && printf '%s' "$payload" | bash "$HERE/notify-desktop.sh" >/dev/null 2>&1 </dev/null
  bash "$HERE/send-webhook.sh" --event-type gate --gate-type "$1" --context "$2" >/dev/null 2>&1 </dev/null
  return 0
}

# ---- the per-run lock (tick, the sampler, hold and release never interleave a state change) -----------------
H_LOCKED=""
_h_lock() {
  local f="$H_AD/$H_RUN.hold.lock" i=0 p
  while :; do
    if ( set -C; printf '%s\n' "$$" > "$f" ) 2>/dev/null; then H_LOCKED="$f"; return 0; fi
    p="$(sed -n 1p "$f" 2>/dev/null)"
    case "$p" in ''|*[!0-9]*) ;; *) kill -0 "$p" 2>/dev/null || { rm -f "$f"; continue; } ;; esac
    [ -n "$p" ] || { rm -f "$f"; continue; }
    i=$((i + 1)); [ "$i" -lt 50 ] || return 1
    sleep 0.1
  done
}
_h_unlock() { [ -n "$H_LOCKED" ] && [ "$(sed -n 1p "$H_LOCKED" 2>/dev/null)" = "$$" ] && rm -f "$H_LOCKED"; H_LOCKED=""; return 0; }
trap '_h_unlock' EXIT

# ---- the rule ------------------------------------------------------------------------------------
# _h_rule_check <file> — prints the normalised rule, or `bad<TAB><why>`
H_RULE_JQ='
  def num: type == "number";
  def keys_ok(o): (o | type) == "object" and (o | length) > 0
    and all(o | keys[]; IN("load_per_cpu_at_least", "mem_pressure_at_least", "swap_used_mb_at_least", "free_disk_mb_below", "volume"))
    and ((o.load_per_cpu_at_least // 1) | num and . > 0)
    and ((o.mem_pressure_at_least // "busy") | IN("busy", "overloaded"))
    and ((o.swap_used_mb_at_least // 1) | num and . >= 0 and floor == .)
    and ((o.free_disk_mb_below // 1) | num and . > 0 and floor == .)
    and (if o | has("free_disk_mb_below") then ((o.volume // "") | type == "string" and startswith("/")) else (o | has("volume") | not) end)
    and ([o | keys[] | select(. != "volume")] | length) > 0;
  if type != "object" then "bad\tthe rule is not a JSON object"
  elif ([keys[] | select(IN("schema_version", "enter", "enter_for_s", "exit", "calm_s", "scope", "set_at") | not)] | length) > 0
    then "bad\tunknown key(s): \([keys[] | select(IN("schema_version", "enter", "enter_for_s", "exit", "calm_s", "scope", "set_at") | not)] | join(", "))"
  elif (keys_ok(.enter) | not) then "bad\tenter must be a non-empty object of known keys with valid values"
  elif (keys_ok(.exit) | not) then "bad\texit must be a non-empty object of known keys with valid values"
  elif ((.enter_for_s | num and . >= 0 and floor == .) | not) then "bad\tenter_for_s must be a whole number of seconds"
  elif ((.calm_s | num and . >= 0 and floor == .) | not) then "bad\tcalm_s must be a whole number of seconds"
  elif ((.scope // "all_runs") | IN("all_runs", "parallel_runs") | not) then "bad\tscope must be all_runs or parallel_runs"
  else {schema_version: 1, enter, enter_for_s, exit, calm_s, scope: (.scope // "all_runs")} + (if has("set_at") then {set_at} else {} end) | tojson end'
_h_rule_check() { "$JQ" -r "$H_RULE_JQ" "$1" 2>/dev/null || printf 'bad\tnot readable JSON\n'; }
# _h_rule — prints the rule (compact JSON) or nothing (absent or unreadable: reads as no rule)
_h_rule() { local r; [ -f "$RULE_FILE" ] || return 0; r="$(_h_rule_check "$RULE_FILE")"; case "$r" in "bad$TAB"*|'') return 0 ;; esac; printf '%s' "$r"; }

# ---- hold / release ------------------------------------------------------------------------------
H_LANE=""; H_BY=owner; H_REASON=""; H_OWNER=""; H_AFTER_CALM=0; H_BY_SET=0
_h_parse() {
  H_LANE=""; H_BY=owner; H_REASON=""; H_OWNER=""; H_AFTER_CALM=0; H_BY_SET=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --lane) H_LANE="${2:-}"; _h_lane_ok "$H_LANE" || die2 "--lane needs L<n>"; shift 2 ;;
      --by) H_BY="${2:-}"; H_BY_SET=1; case "$H_BY" in owner|rule) ;; *) die2 "--by must be owner or rule" ;; esac; shift 2 ;;
      --reason) [ "$#" -ge 2 ] || die2 "--reason needs a value"; H_REASON="$2"; shift 2 ;;
      --owner-command) [ "$#" -ge 2 ] || die2 "--owner-command needs a value"; H_OWNER="$2"; shift 2 ;;
      --after-calm) H_AFTER_CALM=1; shift ;;
      *) die2 "unknown argument '$1'" ;;
    esac
  done
}
_h_scope() { if [ -n "$H_LANE" ]; then printf '%s' "$H_LANE"; else printf 'run %s' "$H_RUN"; fi; }
_h_authority() {   # 0 when this call may act; prints the refusal otherwise (returns its exit code)
  if [ "$H_BY" = owner ] && [ -z "$H_OWNER" ]; then echo "automate-hold: BLOCKED — no owner command — need the owner"; return 3; fi
  if [ "$H_BY" = rule ] && [ -z "$(_h_rule)" ]; then echo "automate-hold: refused — --by rule without a rule (hold: no rule)"; return 1; fi
  return 0
}

# _h_do_hold <by> <reason> — under the lock; prints the outcome line
_h_do_hold() {
  local by="$1" why="$2" rec st oby since ts
  rec="$(_h_get "$H_LANE")"; st="$(_h_field "$rec" state)"; oby="$(_h_field "$rec" by)"
  if [ "$st" = held ]; then
    if [ "$oby" = owner ] || [ "$by" = "$oby" ]; then echo "automate-hold: already held — $(_h_scope) — $oby since $(_h_field "$rec" since)"; return 0; fi
    # an owner hold over a rule hold: the owner's wins (the rule never releases it now)
    since="$(_h_field "$rec" since)"
    _h_put "$H_LANE" "$(_h_rec held owner "$since" "$why")" || { echo "automate-hold: refused — cannot write the hold"; return 1; }
    _h_progress "hold: entered — owner — ${H_LANE:+$H_LANE — }$(clean "$why") (over the rule's hold since $since)"
    echo "automate-hold: held — $(_h_scope) — owner since $since"; return 0
  fi
  ts="$(now_utc)"
  [ "$st" = releasing ] && ts="$(_h_field "$rec" since)"
  _h_put "$H_LANE" "$(_h_rec held "$by" "$ts" "$why")" || { echo "automate-hold: refused — cannot write the hold"; return 1; }
  _h_progress "hold: entered — $by — ${H_LANE:+$H_LANE — }$(clean "$why")"
  _h_notify run_hold_entered "/automate run $H_RUN: $(_h_scope) held ($by): $(clean "$why") — nothing new starts until it is released"
  echo "automate-hold: held — $(_h_scope) — $by since $ts"
}

h_hold() {
  local rf="${1:-}"; shift || true
  _h_parse "$@"
  _h_ctx "$rf" || { echo "automate-hold: refused — not a run file: ${rf:-<none>}"; return 1; }
  [ -n "$H_REASON" ] || die2 "hold needs --reason <text>"
  [ -n "$H_LANE" ] || grep -q '^## Run Config' "$H_RF" || { echo "automate-hold: refused — $H_RF has no ## Run Config"; return 1; }
  local rc; _h_authority; rc=$?; [ "$rc" = 0 ] || return "$rc"
  _h_lock || { echo "automate-hold: refused — the hold lock of $H_RUN is busy"; return 1; }
  _h_do_hold "$H_BY" "$H_REASON"; rc=$?
  _h_unlock; return "$rc"
}

# _h_way_back — runs auto-resume's hold_released; 0 when it acted (or had nothing to do), 1 when another
# resumer holds the claim (the other release finishes the way back)
_h_way_back() {
  local out
  if [ -n "$H_LANE" ]; then out="$(bash "$AUTO_RESUME" fire "$H_RF" --trigger hold_released --lane "$H_LANE" 2>&1 </dev/null)"
  else out="$(bash "$AUTO_RESUME" fire "$H_RF" --trigger hold_released 2>&1 </dev/null)"; fi
  [ -z "$out" ] || printf '%s\n' "$out"
  case "$out" in *"held — claimed by"*|*"another resumer"*|*"claim taken by"*) return 1 ;; esac
  return 0
}

# _h_do_release <by> <calm detail> — marks releasing under the lock, runs the way back outside it, then clears
_h_do_release() {
  local by="$1" calm="$2" rec st oby
  _h_lock || { echo "automate-hold: refused — the hold lock of $H_RUN is busy"; return 1; }
  rec="$(_h_get "$H_LANE")"; st="$(_h_field "$rec" state)"; oby="$(_h_field "$rec" by)"
  case "$st" in
    held)
      if [ "$by" = rule ] && [ "$oby" = owner ]; then _h_unlock; echo "automate-hold: refused — $(_h_scope) is an owner hold; only the owner releases it"; return 1; fi
      _h_put "$H_LANE" "$(_h_rec releasing "$oby" "$(_h_field "$rec" since)" "$(_h_field "$rec" reason)")" \
        || { _h_unlock; echo "automate-hold: refused — cannot write the hold"; return 1; }
      _h_progress "hold: released — $by${H_LANE:+ — $H_LANE}${calm:+ — $calm}"
      _h_notify run_hold_released "/automate run $H_RUN: $(_h_scope) released ($by${calm:+, $calm}) — held work comes back through its resume paths"
      echo "automate-hold: releasing — $(_h_scope) — $by" ;;
    releasing) echo "automate-hold: releasing — $(_h_scope) — continuing a release in progress" ;;
    *) _h_unlock; echo "automate-hold: not held — $(_h_scope)"; return 0 ;;
  esac
  _h_unlock
  _h_way_back || return 0
  _h_lock || return 0
  [ "$(_h_field "$(_h_get "$H_LANE")" state)" = releasing ] && _h_put "$H_LANE" ""
  _h_unlock
  echo "automate-hold: released — $(_h_scope)"
}

h_release() {
  local rf="${1:-}"; shift || true
  _h_parse "$@"
  _h_ctx "$rf" || { echo "automate-hold: refused — not a run file: ${rf:-<none>}"; return 1; }
  local rc; _h_authority; rc=$?; [ "$rc" = 0 ] || return "$rc"
  if [ "$H_AFTER_CALM" = 1 ]; then
    [ "$H_BY" = owner ] || die2 "--after-calm is the owner's"
    local rule rec; rule="$(_h_rule)"
    [ -n "$rule" ] || { echo "automate-hold: refused — --after-calm needs the owner's rule (hold: no rule); release it now instead"; return 1; }
    _h_lock || { echo "automate-hold: refused — the hold lock of $H_RUN is busy"; return 1; }
    rec="$(_h_get "$H_LANE")"
    if [ "$(_h_field "$rec" state)" != held ] || [ "$(_h_field "$rec" by)" != owner ]; then
      _h_unlock; echo "automate-hold: nothing to hand over — $(_h_scope) is not an owner hold"; return 0
    fi
    _h_put "$H_LANE" "$(_h_rec held rule "$(_h_field "$rec" since)" "$(_h_field "$rec" reason)")" || { _h_unlock; echo "automate-hold: refused — cannot write the hold"; return 1; }
    _h_progress "hold: handed to the rule — ${H_LANE:+$H_LANE — }it releases after calm $("$JQ" -r '.calm_s' <<<"$rule")s"
    _h_unlock
    echo "automate-hold: held — $(_h_scope) — handed to the rule (released after its calm period)"
    return 0
  fi
  _h_do_release "$H_BY" ""
}

# ---- check ---------------------------------------------------------------------------------------
_h_says() { printf 'hold: %s since %s' "$(_h_field "$1" by)" "$(_h_field "$1" since)"; }
h_check() {
  local rf="${1:-}" lane="" rec; shift || true
  [ "${1:-}" = --lane ] && lane="${2:-}"
  _h_ctx "$rf" || return 1
  rec="$(_h_run_rec "$H_RF")"
  [ "$(_h_field "$rec" state)" = held ] && { _h_says "$rec"; return 0; }
  if [ -n "$lane" ] && _h_lane_ok "$lane"; then
    rec="$(_h_lane_rec "$lane")"
    [ "$(_h_field "$rec" state)" = held ] && { _h_says "$rec"; return 0; }
  fi
  return 1
}
# _h_lane_json_of <lane checkout> — prints `<parent runfile>\t<lane>` for a lane clone, nothing otherwise
_h_lane_of() {
  local j="$1/.supervisor/lane.json" l p pr
  [ -s "$j" ] || return 0
  l="$("$JQ" -r '.lane // empty' "$j" 2>/dev/null)"; p="$("$JQ" -r '.parent_run_id // empty' "$j" 2>/dev/null)"
  pr="$("$JQ" -r '.primary // empty' "$j" 2>/dev/null)"
  _h_lane_ok "$l" && [ -n "$p" ] && [ -n "$pr" ] || return 0
  printf '%s\t%s\n' "$pr/.supervisor/automate/$p.md" "$l"
}
h_check_runfile() {
  local rf="${1:-}" top x
  [ -f "$rf" ] || return 1
  top="$(cd "$(dirname "$rf")/../.." 2>/dev/null && pwd -P)" || return 1
  x="$(_h_lane_of "$top")"
  if [ -n "$x" ]; then h_check "${x%%$TAB*}" --lane "${x#*$TAB}"; return $?; fi
  h_check "$rf"
}
h_check_checkout() {
  local d="${1:-}" top x f
  [ -n "$d" ] && [ -d "$d" ] || return 1
  top="$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)" || top="$d"
  top="$(cd "$top" 2>/dev/null && pwd -P)" || return 1
  x="$(_h_lane_of "$top")"
  if [ -n "$x" ]; then h_check "${x%%$TAB*}" --lane "${x#*$TAB}"; return $?; fi
  [ -d "$top/.supervisor/automate" ] || return 1
  while IFS= read -r f; do
    [ -n "$f" ] && [ "$(_h_status "$f")" != done ] || continue
    h_check "$f" && return 0
  done <<EOF
$(grep -l '^-[[:space:]]*hold:[[:space:]]*held' "$top"/.supervisor/automate/*.md 2>/dev/null)
EOF
  return 1
}

_h_hold_obj() {   # <record> <scope> — one hold object, or null
  local r="$1"
  [ -n "$r" ] || { printf 'null'; return 0; }
  "$JQ" -cn --arg st "$(_h_field "$r" state)" --arg by "$(_h_field "$r" by)" --arg s "$(_h_field "$r" since)" \
    --arg why "$(_h_field "$r" reason)" --arg sc "$2" '{state: $st, by: $by, since: $s, reason: $why, scope: $sc}'
}
# hold-json <parent_runfile> — {run, lanes: {L<n>: <effective hold>}} for lane-status (fail SAFE: the empty doc)
h_hold_json() {
  local run lanes="{}" t lane rest rec obj
  _h_ctx "${1:-}" || { printf '{"run":null,"lanes":{}}\n'; return 0; }
  run="$(_h_hold_obj "$(_h_run_rec "$H_RF")" run)"
  t="$H_AD/$H_RUN.lanes"
  if [ -f "$t" ]; then
    while IFS="$TAB" read -r lane rest; do
      _h_lane_ok "$lane" || continue
      rec="$(_h_lane_rec "$lane")"
      if [ -n "$rec" ]; then obj="$(_h_hold_obj "$rec" lane)"
      elif [ "$run" != null ]; then obj="$run"; else continue; fi
      lanes="$("$JQ" -c --arg l "$lane" --argjson o "$obj" '. + {($l): $o}' <<<"$lanes")"
    done < "$t"
  fi
  "$JQ" -cn --argjson r "$run" --argjson l "$lanes" '{run: $r, lanes: $l}'
}

# ---- the sample and the evaluator ----------------------------------------------------------------
_h_sample() {   # <volume|''> — machine-health JSON (no process scan)
  if [ -n "${LOOMWRIGHT_HOLD_SAMPLE_CMD:-}" ]; then bash -c "$LOOMWRIGHT_HOLD_SAMPLE_CMD" 2>/dev/null </dev/null; return 0; fi
  if [ -n "$1" ]; then bash "$HERE/machine-health.sh" --json --no-procs --disk "$1" 2>/dev/null </dev/null
  else bash "$HERE/machine-health.sh" --json --no-procs 2>/dev/null </dev/null; fi
}
# _h_eval <rule> <sample> — prints `<enter 0|1>\t<calm 0|1>\t<why entered>`
H_EVAL_JQ='
  def lvl: if . == "overloaded" then 3 elif . == "busy" then 2 elif . == "ok" then 1 else 0 end;
  ($s.load.load1) as $l | ($s.cpus) as $c
  | (if ($l | type) == "number" and ($c | type) == "number" and $c > 0 then $l / $c else null end) as $lpc
  | ($s.memory.pressure // "unknown") as $mp | ($s.memory.swap_used_mb) as $sw
  | def freeof(v): ([$s.disks[]? | select((.paths // []) | index(v)) | .free_mb] | first) // null;
    def met(o): [
      (if o | has("load_per_cpu_at_least") then (if $lpc == null then false else $lpc >= o.load_per_cpu_at_least end) else empty end),
      (if o | has("mem_pressure_at_least") then (($mp | lvl) >= (o.mem_pressure_at_least | lvl)) else empty end),
      (if o | has("swap_used_mb_at_least") then (if ($sw | type) != "number" then false else $sw >= o.swap_used_mb_at_least end) else empty end),
      (if o | has("free_disk_mb_below") then (freeof(o.volume) as $f | if ($f | type) != "number" then false else $f < o.free_disk_mb_below end) else empty end)
    ];
    def why(o): [
      (if o | has("load_per_cpu_at_least") and $lpc != null and $lpc >= o.load_per_cpu_at_least then "load \($l)/\($c) CPUs >= \(o.load_per_cpu_at_least)x" else empty end),
      (if o | has("mem_pressure_at_least") and (($mp | lvl) >= (o.mem_pressure_at_least | lvl)) then "memory pressure \($mp)" else empty end),
      (if o | has("swap_used_mb_at_least") and ($sw | type) == "number" and $sw >= o.swap_used_mb_at_least then "swap \($sw) MB" else empty end),
      (if o | has("free_disk_mb_below") and (freeof(o.volume) | type) == "number" and freeof(o.volume) < o.free_disk_mb_below then "disk \(o.volume) free \(freeof(o.volume)) MB" else empty end)
    ] | join(", ");
  "\(if any(met($r.enter)[]; .) then 1 else 0 end)\t\(if any(met($r.exit)[]; .) then 0 else 1 end)\t\(why($r.enter))"'

_h_streak_file() { printf '%s' "$H_AD/$H_RUN.hold-streak"; }
_h_streak_get() { sed -n 1p "$(_h_streak_file)" 2>/dev/null; }   # `<phase>\t<since epoch>`
_h_streak_set() { if [ -z "$1" ]; then rm -f "$(_h_streak_file)"; else printf '%s\t%s\n' "$1" "$2" > "$(_h_streak_file)"; fi; }

# h_tick_run <parent_runfile> — one evaluation of the owner's rule for one run (the sampler and tick)
h_tick_run() {
  local rf="${1:-}" rule sample ev enter calm why rec st by now sk ph since need vol
  _h_ctx "$rf" || { echo "hold-tick: skipped — not a run file: ${rf:-<none>}"; return 0; }
  [ ! -f "$H_PRIMARY/.supervisor/lane.json" ] || { echo "hold-tick: $H_RUN — skipped (a lane clone; its parent run is evaluated)"; return 0; }
  rule="$(_h_rule)"
  [ -n "$rule" ] || { echo "hold: no rule"; return 0; }
  if [ "$("$JQ" -r .scope <<<"$rule")" = parallel_runs ] && ! _h_rc_has "$H_RF" parallel; then
    echo "hold-tick: $H_RUN — skipped (the rule's scope is parallel_runs)"; return 0
  fi
  vol="$("$JQ" -r '.enter.volume // .exit.volume // empty' <<<"$rule")"
  sample="$(_h_sample "$vol")"
  "$JQ" -e 'type == "object"' >/dev/null 2>&1 <<<"$sample" || sample='{}'
  ev="$("$JQ" -r --argjson r "$rule" --argjson s "$sample" -n "$H_EVAL_JQ" 2>/dev/null)"
  [ -n "$ev" ] || ev="0${TAB}1${TAB}"
  IFS="$TAB" read -r enter calm why <<<"$ev"
  _h_lock || { echo "hold-tick: $H_RUN — busy (another evaluator holds the hold lock)"; return 0; }
  now="$(now_s)"; sk="$(_h_streak_get)"; ph="${sk%%$TAB*}"; since="${sk#*$TAB}"
  case "$since" in ''|*[!0-9]*) ph=""; since="" ;; esac
  rec="$(_h_run_rec "$H_RF")"; st="$(_h_field "$rec" state)"; by="$(_h_field "$rec" by)"
  [ -n "$st" ] || st=none
  case "$st" in
    none|releasing)
      if [ "$enter" = 1 ]; then
        need="$("$JQ" -r .enter_for_s <<<"$rule")"
        if [ "$ph" != enter ]; then _h_streak_set enter "$now"; since="$now"; fi
        if [ $((now - since)) -ge "$need" ]; then
          H_LANE=""; _h_do_hold rule "rule: $why for $((now - since))s" >/dev/null
          _h_streak_set "" ""
          echo "hold-tick: $H_RUN — held by the rule ($why for $((now - since))s)"
        else echo "hold-tick: $H_RUN — $st — enter streak $((now - since))s/${need}s ($why)"; fi
      else
        [ -z "$ph" ] || _h_streak_set "" ""
        echo "hold-tick: $H_RUN — $st — below the enter level"
      fi
      _h_unlock ;;
    held)
      if [ "$by" = owner ]; then
        [ -z "$ph" ] || _h_streak_set "" ""
        _h_unlock; echo "hold-tick: $H_RUN — held by the owner — the rule never releases an owner hold"; return 0
      fi
      if [ "$calm" = 1 ]; then
        need="$("$JQ" -r .calm_s <<<"$rule")"
        if [ "$ph" != calm ]; then _h_streak_set calm "$now"; since="$now"; fi
        if [ $((now - since)) -ge "$need" ]; then
          _h_streak_set "" ""; _h_unlock
          H_LANE=""; _h_do_release rule "calm $((now - since))s" >/dev/null
          echo "hold-tick: $H_RUN — released by the rule (calm $((now - since))s)"; return 0
        fi
        _h_unlock; echo "hold-tick: $H_RUN — held by the rule — calm streak $((now - since))s/${need}s"
      else
        [ -z "$ph" ] || _h_streak_set "" ""
        _h_unlock; echo "hold-tick: $H_RUN — held by the rule — not calm yet"
      fi ;;
    *) _h_unlock; echo "hold-tick: $H_RUN — unreadable hold state '$st' — nothing done" ;;
  esac
  return 0
}

h_tick() {
  local root="" f n=0
  while [ "$#" -gt 0 ]; do
    case "$1" in --root) [ "$#" -ge 2 ] || die2 "tick: --root needs a directory"; root="$2"; shift 2 ;; *) die2 "tick: unknown argument '$1'" ;; esac
  done
  [ -n "$(_h_rule)" ] || { echo "hold: no rule"; return 0; }
  [ -n "$root" ] || root="$(git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$root" ] && [ -d "$root/.supervisor/automate" ] || { echo "hold-tick: no runs under ${root:-<none>}"; return 0; }
  [ ! -f "$root/.supervisor/lane.json" ] || { echo "hold-tick: skipped — a lane clone (its parent run is evaluated)"; return 0; }
  for f in "$root"/.supervisor/automate/*.md; do
    [ -f "$f" ] && _h_is_run_file "$f" || continue
    if [ "$(_h_status "$f")" = running ] || [ -n "$(_h_run_rec "$f")" ]; then h_tick_run "$f"; n=$((n + 1)); fi
  done
  [ "$n" -gt 0 ] || echo "hold-tick: no running or held runs under $root"
  return 0
}

# ---- rule ----------------------------------------------------------------------------------------
_h_rule_progress() {   # one ## Progress line on each running run of this checkout
  local root f; root="$(git rev-parse --show-toplevel 2>/dev/null)"
  [ -n "$root" ] || return 0
  for f in "$root"/.supervisor/automate/*.md; do
    [ -f "$f" ] && _h_is_run_file "$f" && [ "$(_h_status "$f")" = running ] || continue
    bash "$HELPERS" progress-append "$f" "$(now_utc) $1" >/dev/null 2>&1
  done
  return 0
}
h_rule() {
  local sub="${1:-}" r tmp
  case "$sub" in
    show)
      [ -f "$RULE_FILE" ] || { echo "hold: no rule"; return 0; }
      r="$(_h_rule_check "$RULE_FILE")"
      case "$r" in "bad$TAB"*) echo "hold: rule unreadable — ${r#bad$TAB} (reads as no rule)"; return 0 ;; esac
      "$JQ" . <<<"$r" ;;
    set)
      [ -n "${2:-}" ] && [ -f "$2" ] || die2 "rule set needs a readable JSON file"
      r="$(_h_rule_check "$2")"
      case "$r" in "bad$TAB"*|'') echo "automate-hold: rule refused — ${r#bad$TAB} (the old rule is kept)" >&2; return 2 ;; esac
      r="$("$JQ" -c --arg at "$(now_utc)" '. + {set_at: $at}' <<<"$r")"
      mkdir -p "$(dirname "$RULE_FILE")" 2>/dev/null || { echo "automate-hold: refused — cannot create $(dirname "$RULE_FILE")"; return 1; }
      tmp="$RULE_FILE.tmp.$$"
      printf '%s\n' "$r" > "$tmp" && mv -f "$tmp" "$RULE_FILE" || { rm -f "$tmp"; echo "automate-hold: refused — cannot write $RULE_FILE"; return 1; }
      _h_rule_progress "hold: rule set — $("$JQ" -c '{enter, enter_for_s, exit, calm_s, scope}' <<<"$r")"
      echo "automate-hold: rule set — $RULE_FILE" ;;
    clear)
      [ -f "$RULE_FILE" ] || { echo "hold: no rule"; return 0; }
      rm -f "$RULE_FILE" || { echo "automate-hold: refused — cannot remove $RULE_FILE"; return 1; }
      _h_rule_progress "hold: rule cleared"
      echo "automate-hold: rule cleared — a hold already in place stays until it is released" ;;
    *) die2 "usage: rule show | set <json-file> | clear" ;;
  esac
}

# ---- status --------------------------------------------------------------------------------------
h_status() {
  local rf="${1:-}" json=0 rule sample hj lanes="[]" t lane path item run pid st rest sk ph since
  shift || true
  [ "${1:-}" = --json ] && json=1
  [ "$json" = 1 ] || die2 "status needs --json"
  _h_ctx "$rf" || { "$JQ" -cn --arg rf "${rf:-}" '{schema_version: 1, error: "not a run file", runfile: $rf}'; return 0; }
  rule="$(_h_rule)"; [ -n "$rule" ] || rule=null
  sample="$(_h_sample "$( [ "$rule" != null ] && "$JQ" -r '.enter.volume // .exit.volume // empty' <<<"$rule")")"
  "$JQ" -e 'type == "object"' >/dev/null 2>&1 <<<"$sample" || sample='{}'
  hj="$(h_hold_json "$H_RF")"
  t="$H_AD/$H_RUN.lanes"
  if [ -f "$t" ]; then
    lanes="$(while IFS="$TAB" read -r lane path item run pid st rest; do
        _h_lane_ok "$lane" || continue
        "$JQ" -cn --arg l "$lane" --arg st "$st" --arg why "$(printf '%s' "$rest" | awk -F'\t' '{ print $NF }')" \
          '{lane: $l, admission: {state: $st, reason: (if $why == "" or $why == "-" then null else $why end)}}'
      done < "$t" | "$JQ" -sc .)"
    [ -n "$lanes" ] || lanes="[]"
  fi
  sk="$(_h_streak_get)"; ph="${sk%%$TAB*}"; since="${sk#*$TAB}"
  case "$since" in ''|*[!0-9]*) ph=""; since="" ;; esac
  "$JQ" -cn --arg run "$H_RUN" --arg rf "$H_RF" --argjson h "$hj" --argjson lanes "$lanes" --argjson rule "$rule" \
    --argjson s "$sample" --arg ph "$ph" --arg since "$since" '
    {schema_version: 1, run_id: $run, runfile: $rf, hold: $h.run,
     lanes: [$lanes[] | . as $x | {lane: $x.lane, hold: ($h.lanes[$x.lane] // null), admission: $x.admission}],
     rule: $rule,
     streak: {phase: (if $ph == "" then null else $ph end),
              since: (if $since == "" then null else ($since | tonumber | todate) end)},
     machine: ($s.admission // null),
     warnings: ($s.warnings // [])}'
}

case "${1:-}" in
  hold) shift; h_hold "$@" ;;
  release) shift; h_release "$@" ;;
  status) shift; h_status "$@" ;;
  rule) shift; h_rule "$@" ;;
  tick) shift; h_tick "$@" ;;
  tick-run) shift; h_tick_run "$@" ;;
  check) shift; h_check "$@" ;;
  check-runfile) shift; h_check_runfile "$@" ;;
  check-checkout) shift; h_check_checkout "$@" ;;
  hold-json) shift; h_hold_json "$@" ;;
  -h|--help|help) awk 'NR >= 2 && /^#/ { sub(/^# ?/, ""); print; next } NR >= 2 { exit }' "${BASH_SOURCE[0]}" ;;
  *) echo "usage: automate-hold.sh hold|release|status|rule|tick|tick-run|check|check-runfile|check-checkout|hold-json … (--help)" >&2; exit 2 ;;
esac
exit $?
