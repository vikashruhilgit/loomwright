# ==================================================================================================
# _lanes_regime_ok — the CLI advertises a pinnable permission regime.
_lanes_regime_ok() {
  local h; h="$(claude --help 2>&1)" || true
  case "$h" in *--permission-prompt-tool*) ;; *) return 1 ;; esac
  case "$h" in *--allowedTools*) ;; *) return 1 ;; esac
  case "$h" in *--disallowedTools*) ;; *) return 1 ;; esac
  return 0
}

# _lanes_admission — prints the HELD reason and returns 1 when the launch must hold. The owner's HOLD
# (automate-hold.sh: the run's `- hold: held` line, or this lane's own <parent>.<lane>.hold) is checked FIRST,
# before the memory trip and the load read: a held lane always reads `hold: <by> since <ts>`, whatever the load.
_lanes_admission() { _lanes_admission_hold && _lanes_admission_machine; }
# _lanes_admission_hold — the owner-hold half of admission, for LN_LANE (the run's hold, or that lane's own).
_lanes_admission_hold() {
  local hw
  if hw="$(bash "${LOOMWRIGHT_HOLD_CMD:-$HERE/automate-hold.sh}" check "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" --lane "$LN_LANE" 2>/dev/null)" \
     && [ -n "$hw" ]; then printf '%s' "$hw"; return 1; fi
  return 0
}
# _lanes_admission_machine — the machine half (the memory trip, then the ONE load read), the same for every lane of
# the run: lane-wait reads it once per poll and checks each lane's hold on its own (_lanes_wait_deliverable).
_lanes_admission_machine() {
  _lanes_trip_live "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.memory-pressure" && { printf 'memory_pressure'; return 1; }
  local cmd="${LOOMWRIGHT_MACHINE_LOAD_CMD:-$HERE/machine-load.sh}" st=unknown
  if [ -f "$cmd" ]; then st="$(bash "$cmd" --json 2>/dev/null | jq -r '.state // "unknown"' 2>/dev/null | head -1)"; fi
  case "$st" in
    overloaded) printf 'load overloaded'; return 1 ;;
    busy)
      local rs="${LOOMWRIGHT_LANE_RECHECK_S:-60}" now t e
      case "$rs" in ''|*[!0-9]*) rs=60 ;; esac
      now="$(date -u +%s)"
      for t in $(awk -F'\t' '!/^#/ && $9 != "-" { print $9 }' "$LN_TABLE" 2>/dev/null); do
        e="$(jq -n --arg t "$t" '$t | fromdateiso8601' 2>/dev/null)" || continue
        case "$e" in ''|*[!0-9]*) continue ;; esac
        if [ $((now - e)) -lt "$rs" ]; then printf 'load busy'; return 1; fi
      done ;;
  esac
  return 0
}

# Launch lock (one per lane: <table>.<lane>.launch.lock, the _lt_lock helper): held from _lanes_gate's
# "not already running" check until _lanes_spawn has recorded the new pid in the lane table and that
# pid reads alive (lanes_proc_alive), so two overlapping lane-launch / lane-answer calls for one lane
# never both spawn: the second waits, then sees the lane running and is refused. Never held across
# the session-id wait, and never taken twice by one process.
# A refusal's reason is left in LN_LOCK_WHY, for the caller to print.
LN_LAUNCH_LOCKED=0; LN_LOCK_WHY=""
# lane-remove holds it from before its last refusal checks until the lane is gone, and so does lane-scope-decide defer /
# drop: a launch that waited for it meanwhile finds no lane, and is refused here instead of starting a session in a deleted directory.
_lanes_launch_lock() {
  LN_LOCK_WHY="launch lock busy (another command is working on this lane)"
  _lt_lock "$LN_TABLE.$LN_LANE.launch" || return 1; LN_LAUNCH_LOCKED=1   # LAUNCHLOCK
  [ ! -s "$LN_DIR/.supervisor/lane.json" ] || return 0
  _lanes_launch_unlock; LN_LOCK_WHY="the lane was removed while this call waited for its launch lock"; return 1
}
_lanes_launch_unlock() { [ "$LN_LAUNCH_LOCKED" = 1 ] || return 0; _lt_unlock "$LN_TABLE.$LN_LANE.launch"; LN_LAUNCH_LOCKED=0; }

# ---- gate opt-out carry (launch contract 3a) --------------------------------------------------------
# _lanes_optout_set — the test-integrity guard's opt-out is set in THIS process's environment: the SAME
# predicate guard-test-integrity.sh applies (`= "1"` exactly; any other value is unset).
_lanes_optout_set() { [ "${LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS:-}" = "1" ]; }
# _lanes_optout_file — the coordinator-side fact file (primary's automate dir; never the lane's lane.json).
_lanes_optout_file() { printf '%s' "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.$LN_LANE.gate-optout"; }
# _lanes_optout_record — at a FIRST launch only: record the fact (no value) when the opt-out is set and
# not dropped by --without-gate-optout, else remove any earlier record. Returns 1 when the record cannot
# be written (the caller refuses the launch: an unrecorded opt-out would silently block a later resume).
_lanes_optout_record() {
  local f; f="$(_lanes_optout_file)"
  if _lanes_optout_set && [ "$LN_WITHOUT_OPTOUT" != 1 ]; then
    { printf 'gate_optout_at_launch\t%s\n' "$(now_utc)" > "$f.tmp.$$" && mv "$f.tmp.$$" "$f"; } 2>/dev/null \
      || { rm -f "$f.tmp.$$" 2>/dev/null; return 1; }
  else
    rm -f "$f" 2>/dev/null
  fi
  return 0
}
LN_WITHOUT_OPTOUT=0; LN_STRIP_OPTOUT=0; LN_GATE_OPTOUT_BLOCKED=0
# LN_OPTOUT_ONCE=1 — THIS spawn carries the opt-out in its own environment (LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 after
# every -u), set ONLY by lane-answer delivering the owner's AUT-OPTOUT `Relaunch with the opt-out` (relay.sh
# _lanes_optout_once). Never a flag, never written anywhere: no `.gate-optout` fact (a resume records none), so the
# next launch of the lane runs without it and is not BLOCKED for lacking it.
LN_OPTOUT_ONCE=0

# _lanes_gate <owner_cmd> [<resume 0|1>] — authority, liveness, the gate opt-out carry (resumes only),
# regime, admission. Prints the first line; returns the exit code. LN_GATE_OPTOUT_BLOCKED=1 marks the
# opt-out refusal (lane-answer keeps its validated answer pending on it, as on HELD).
_lanes_gate() {
  local owner="$1" resume="${2:-0}" why
  LN_GATE_OPTOUT_BLOCKED=0
  if [ -z "$owner" ]; then
    echo "lane-launch: BLOCKED — $LN_LANE — no owner-invoked command — need the owner"
    _lt_set "$LN_TABLE" "$LN_LANE" 8 blocked_launch 10 "no owner-invoked command"; return 3
  fi
  if lanes_proc_alive "$(_lt_get "$LN_TABLE" "$LN_LANE" 5)" "$(_lt_get "$LN_TABLE" "$LN_LANE" 6)" "$LN_DIR"; then
    echo "lane-launch: refused — $LN_LANE — already running (pid $(_lt_get "$LN_TABLE" "$LN_LANE" 5))"; return 1
  fi
  if [ "$resume" = 1 ] && [ -e "$(_lanes_optout_file)" ] && ! _lanes_optout_set && [ "$LN_WITHOUT_OPTOUT" != 1 ] && [ "$LN_OPTOUT_ONCE" != 1 ]; then
    echo "lane-launch: BLOCKED — $LN_LANE — launched with the test-integrity guard's opt-out; this resume's environment lacks it — re-run the same command with it set, or add --without-gate-optout to resume without it — need the owner"
    LN_GATE_OPTOUT_BLOCKED=1
    _lt_set "$LN_TABLE" "$LN_LANE" 8 blocked_launch 10 "launched with the test-integrity guard's opt-out; this resume's environment lacks it"; return 3
  fi
  if ! _lanes_regime_ok; then
    echo "lane-launch: BLOCKED — $LN_LANE — CLI advertises no pinnable permission regime — need the owner"
    _lt_set "$LN_TABLE" "$LN_LANE" 8 blocked_launch 10 "no pinnable permission regime"; return 3
  fi
  if ! why="$(_lanes_admission)"; then
    echo "lane-launch: HELD — $LN_LANE — $why"
    _lt_set "$LN_TABLE" "$LN_LANE" 8 held_for_load 10 "$why"; return 4
  fi
  # --without-gate-optout: the owner chose to run without it — drop it from the spawn's environment and,
  # on a resume, clear the recorded fact (only now: a refused or HELD call leaves the record unchanged).
  if [ "$LN_WITHOUT_OPTOUT" = 1 ]; then
    LN_STRIP_OPTOUT=1
    [ "$resume" = 1 ] && rm -f "$(_lanes_optout_file)" 2>/dev/null
  fi
  return 0
}

# _lanes_spawn <prompt|''> <session_id|''> <label> — the detached nohup wrapper around `claude -p`.
# Sets LN_SPAWN_PID and LN_SPAWN_SID (the `system/init` session id, '' when none appeared). The env
# carries LOOMWRIGHT_LANE_RESUME_PATH = LN_RESUME_PATH (set only by a `--resume-run` launch; empty
# otherwise) — how the lane's own engine learns which resume path it is on (§14 INIT).
LN_RESUME_PATH=""; LN_SPAWN_PID=""; LN_SPAWN_SID=""
# _lanes_mcp_set <checkout> — the session's connector set, read-only. `.supervisor/config.json` key
# phase_mcp_servers (absent or [] ⇒ the empty set) names project connectors; each is looked up in the checkout's
# `.mcp.json` under `.mcpServers.<name>`. Sets LN_MCP (the inline {"mcpServers":{…}} JSON of the found ones, ''
# for none), LN_MCP_MISSING (names not found, space-separated: a name is the whole string [A-Za-z0-9_.-]+ —
# anchored \A…\z, since Oniguruma's $ also matches before a trailing newline — so it never splits or globs) and
# LN_MCP_BAD (why the setting is malformed, '' when it is not). Malformed: a config.json that is not one readable
# JSON object, a value that is not an array of names, or names requested from a `.mcp.json` that is not one
# readable JSON object with an object mcpServers and object definitions. An absent `.mcp.json` is not malformed.
_lanes_mcp_set() {
  local cf="$1/.supervisor/config.json" mf="$1/.mcp.json" r names t=$'\t'
  LN_MCP=""; LN_MCP_MISSING=""; LN_MCP_BAD=""
  [ -e "$cf" ] || return 0
  r="$(jq -r -s 'if length != 1 or (.[0] | type) != "object" then "bad\tconfig.json is not one JSON object"
    else .[0] | if has("phase_mcp_servers") | not then "ok\t"
    elif (.phase_mcp_servers | type) != "array" then "bad\tphase_mcp_servers is a \(.phase_mcp_servers | type), not an array of names"
    else ([.phase_mcp_servers[] | select(if type == "string" then (test("\\A[A-Za-z0-9_.-]+\\z") | not) else true end)]) as $b
      | if ($b | length) > 0 then "bad\tphase_mcp_servers entry \($b[0] | tojson) is not a name ([A-Za-z0-9_.-]+)"
        else "ok\t" + (.phase_mcp_servers | unique | join(" ")) end end end' "$cf" 2>/dev/null)" \
    || { LN_MCP_BAD="config.json is not readable JSON"; return 0; }
  case "$r" in "bad$t"*) LN_MCP_BAD="${r#bad$t}"; return 0 ;; "ok$t"*) names="${r#ok$t}" ;; *) LN_MCP_BAD="config.json could not be read"; return 0 ;; esac
  [ -n "$names" ] || return 0
  if [ ! -e "$mf" ]; then LN_MCP_MISSING="$names"; return 0; fi
  r="$(jq -c -s --arg w "$names" '($w | split(" ")) as $w
    | if length != 1 or (.[0] | type) != "object" then {bad: ".mcp.json is not one JSON object"}
    else (.[0] | if has("mcpServers") then .mcpServers else {} end) as $s
      | if ($s | type) != "object" then {bad: ".mcp.json mcpServers is not an object"}
      else [$w[] | select(. as $n | $s | has($n))] as $f
        | ([$f[] | select(($s[.] | type) != "object")] | first) as $nb
        | if $nb != null then {bad: ".mcp.json mcpServers.\($nb) is not an object"}
          else {servers: ([$f[] | {key: ., value: $s[.]}] | from_entries),
                missing: [$w[] | select(. as $n | $s | has($n) | not)]} end end end' "$mf" 2>/dev/null)" \
    || { LN_MCP_BAD=".mcp.json is not readable JSON"; return 0; }
  LN_MCP_BAD="$(jq -r '.bad // ""' <<<"$r")"; [ -z "$LN_MCP_BAD" ] || return 0
  LN_MCP_MISSING="$(jq -r '.missing | join(" ")' <<<"$r")"
  jq -e '.servers | length > 0' <<<"$r" >/dev/null && LN_MCP="$(jq -c '{mcpServers: .servers}' <<<"$r")"
  return 0
}
# _lanes_mcp_note <stream log|''> <line> — a launch note: appended to the session's stream log (a non-`{` line, so
# _lanes_scan_init and the wrapper's result count skip it) and echoed on the launcher's own output.
_lanes_mcp_note() {
  [ -n "$1" ] && printf '%s\n' "$2" 2>/dev/null >> "$1"
  printf '%s\n' "$2"
}
# _lanes_claude_flags <checkout> [<stream log>] — sets the LN_FLAGS array: THE headless-session flag list (stream-json
# in/out, the strict-connector flag and the named connector set, the pinned permission regime, the allowlist, the
# deny list with the checkout's own base-branch pushes added, the plugin root, LANE_SYS). One list for a lane
# (_lanes_spawn) and a phase session (phase.sh _lanes_phase_spawn), so the merge / force-push tripwire and the
# connector set can never differ between the two. The base comes from the ONE resolver, resolve-base-branch.sh
# (via wave.sh _lanes_base_of), run in <checkout>. Unresolved/invalid, or a malformed connector setting ⇒
# fail CLOSED: LN_FLAGS emptied, the base's status token on stderr, return 1 — a session is never started
# without its base-branch push tripwire, nor with every connector loaded (both callers return 1 before spawning
# anything, printing LN_FLAGS_WHY). A named connector missing from `.mcp.json` is noted (_lanes_mcp_note into
# <stream log>) and the session starts without it. The connector-set flag takes a variadic value, so it sits
# mid-list, always followed by another flag.
LN_FLAGS_WHY=""
_lanes_claude_flags() {
  local base disallow n
  LN_FLAGS=(); LN_FLAGS_WHY=""
  # the connector setting first: a config.json that is not JSON fails the base resolver too, and checking it
  # first makes that refusal name the connector setting
  _lanes_mcp_set "$1"
  [ -n "$LN_MCP_BAD" ] && { LN_FLAGS_WHY="mcp_setting_malformed: $LN_MCP_BAD"; return 1; }
  if ! base="$(_lanes_base_of "$1" 2>&1)"; then
    LN_FLAGS_WHY="base branch unresolved (status on stderr)"; printf '%s\n' "$base" >&2; return 1
  fi
  for n in $LN_MCP_MISSING; do _lanes_mcp_note "${2:-}" "launch: mcp_connector_missing $n (not in .mcp.json)"; done
  disallow="$LANE_DISALLOWED_FIXED,Bash(git push origin $base:*),Bash(git push origin HEAD:$base:*),Bash(git push origin HEAD:refs/heads/$base:*),Bash(git push -u origin $base:*)"
  LN_FLAGS=(-p --input-format stream-json --output-format stream-json --verbose)
  LN_FLAGS+=(--strict-mcp-config)
  if [ -n "$LN_MCP" ]; then LN_FLAGS+=(--mcp-config "$LN_MCP"); fi
  LN_FLAGS+=(--permission-prompt-tool stdio --permission-mode acceptEdits
    --allowedTools "$LANE_ALLOWED_TOOLS" --disallowedTools "$disallow"
    --plugin-dir "$PLUGIN_ROOT" --append-system-prompt "$LANE_SYS")
}
# _lanes_scan_init <stream_log> <byte offset> — prints the first `system/init` session id written to the log
# after <offset> (one read, no wait); prints nothing when none is there yet.
_lanes_scan_init() {
  tail -c +"$(($2 + 1))" "$1" 2>/dev/null | grep '^{' | jq -r -R 'fromjson? | select(.type == "system" and .subtype == "init") | .session_id // empty' 2>/dev/null | head -1
}
# _lanes_await_init <stream_log> <byte offset> <pid> — prints the `system/init` session id written to the
# log after <offset>, waiting up to LOOMWRIGHT_LANES_INIT_WAIT_S (default 15) seconds while <pid> lives;
# prints nothing when none appeared. A launch-time convenience only: the init line can land after this window
# (it follows the SessionStart hooks), so a reader that needs the id re-scans the log (_lanes_phase_sid).
_lanes_await_init() {
  local log="$1" off="$2" pid="$3" w i=0 s=""
  w="${LOOMWRIGHT_LANES_INIT_WAIT_S:-15}"; case "$w" in ''|*[!0-9]*) w=15 ;; esac
  while [ "$i" -lt $((w * 5)) ]; do
    s="$(_lanes_scan_init "$log" "$off")"
    [ -n "$s" ] && break
    kill -0 "$pid" 2>/dev/null || { sleep 0.2; s="$(_lanes_scan_init "$log" "$off")"; break; }
    sleep 0.2; i=$((i + 1))
  done
  printf '%s' "$s"
}
# _lanes_register <register args...> — the ONE proc-registry.sh call line of this file, shared by the lane wrapper
# (_lanes_spawn) and the session registration of the _lane-run wrapper (lane and phase): the user-scope registry
# only, never a write into the lane directory; fail-safe and fully redirected, so it can never change a launch. No
# cap and no grace here: both are the tables of proc-registry.sh, keyed by --kind (a wrapper entry, registered
# without --owner-pid, takes its WRAPPER grace).
_lanes_register() {
  bash "$HERE/proc-registry.sh" register "$@" </dev/null >/dev/null 2>&1
  return 0
}
# ---- the PR claim holder (pr-claim 03) -------------------------------------------------------------
# Every session the engine starts carries the run's claim holder in its env (never a command prefix): a phase
# session the run file's own holder (phase.sh), a lane its OWN holder — never the coordinator's. The claim's
# other settings (docs/PR_CLAIM.md: the owners, the trusted bots, the on-park hook, …) travel by plain
# inheritance: no launcher unsets or names them.
LN_CLAIM_SH="$HERE/pr-claim.sh"
# _lanes_rc_claim_holder <runfile> — the `- claim_holder: <holder>` line of its `## Run Config` (the one line
# automate-next-step.sh's PICK writes, in scope only); prints nothing when there is none.
_lanes_rc_claim_holder() {
  awk '/^## / { c = ($0 == "## Run Config" || index($0, "## Run Config ") == 1); next }
       c && index($0, "- claim_holder: ") == 1 { v = substr($0, 17); sub(/[[:space:]]+$/, "", v); print v; exit }' "${1:-/dev/null}" 2>/dev/null
  return 0
}
# _lanes_claim_holder — the lane's own holder, printed; nothing when the lane is out of the claim scope. The lane
# run file's `claim_holder:` when present (a --resume-run, a continue or an answer resume re-uses the holder its
# PICK recorded); else, in scope, `pr-claim.sh holder --run-id <the lane's run id>` resolved with the
# coordinator's holder unset, so two lanes never share one. Writes nothing (into the lane directory or anywhere).
# Exit 1 with the helper's first output line when the holder cannot be resolved: the caller refuses the launch, as
# a session whose PR writes the claim guard refuses would only fail mid-drain.
_lanes_claim_holder() {
  local h u rc
  h="$(_lanes_rc_claim_holder "$LN_DIR/.supervisor/automate/$LN_RUN.md")"
  if [ -z "$h" ]; then
    # the scope probe of the lane's origin: `pr-claim.sh probe-url` (the one origin rule, shared with the driver);
    # a missing or non-GitHub origin is out of the claim scope, fail-OPEN
    u="$(bash "$LN_CLAIM_SH" probe-url "$LN_DIR" </dev/null 2>/dev/null)" && [ -n "$u" ] || return 0
    [ "$(bash "$LN_CLAIM_SH" scope "$u" </dev/null 2>/dev/null | tail -n 1)" = in_scope ] || return 0
    h="$(env -u LOOMWRIGHT_CLAIM_HOLDER bash "$LN_CLAIM_SH" holder --run-id "$LN_RUN" </dev/null 2>&1)"; rc=$?
    case "$h" in *"
"*) rc=1; h="${h%%
*}" ;; esac
    if [ "$rc" -ne 0 ] || [ -z "$h" ]; then printf '%s' "${h:-pr-claim.sh holder exited $rc}"; return 1; fi
  fi
  printf '%s' "$h"
}

_lanes_spawn() {
  local prompt="$1" sid="$2" label="$3" in pid st off i s="" ch parent_run
  _lanes_claude_flags "$LN_DIR" "$LN_LOG" || { echo "lane-launch: refused — $LN_LANE — $LN_FLAGS_WHY"; return 1; }
  ch="$(_lanes_claim_holder)" || { echo "lane-launch: refused — $LN_LANE — claim holder unresolved ($ch)"; return 1; }
  # host mode: the lane's OWN host state dir — recorded at its first launch, reused from any coordinator session —
  # never the coordinator's (_lanes_host_state); unresolvable or a recorded dir failing its re-check ⇒ refused
  local hs; hs="$(_lanes_host_state "$LN_DIR" 1)" || { echo "lane-launch: refused — $LN_LANE — host_state_dir_unavailable: $hs"; return 1; }
  # … and its state.md current for the session the lane's repo seed names, before that session (a --continue
  # Supervisor skips INIT) reaches FINALIZE's guard (_lanes_host_state_seed; advisory, the guard fails closed)
  _lanes_host_state_seed "$LN_DIR" "$hs"
  local -a flags=("${LN_FLAGS[@]}")
  [ -n "$sid" ] && flags+=(--resume "$sid")
  local -a envu=(-u CLAUDECODE -u CLAUDE_PID -u LOOMWRIGHT_HOLDER_PID)   # a coordinator's holder pin never reaches a lane
  # … nor a phase session's routing (phase.sh): a lane never inherits the coordinator's run-lock session
  # (its own PICK must take its own lock) or a phase dir (its questions belong in the lane inbox).
  envu+=(-u LOOMWRIGHT_RUN_LOCK_SESSION_ID -u LOOMWRIGHT_PHASE_DIR)
  # … nor the coordinator's claim holder: the lane carries its OWN (_lanes_claim_holder), in scope only
  envu+=(-u LOOMWRIGHT_CLAIM_HOLDER)
  [ "$LN_STRIP_OPTOUT" = 1 ] && envu+=(-u LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS)   # --without-gate-optout
  # the owner's one-launch AUT-OPTOUT grant: in this child's environment only (an assignment, after every -u)
  [ "$LN_OPTOUT_ONCE" = 1 ] && [ "$LN_STRIP_OPTOUT" != 1 ] && envu+=("LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1")
  # the holder as a NAME=VALUE word AFTER every -u (env reads options first, then assignments)
  [ -n "$ch" ] && envu+=("LOOMWRIGHT_CLAIM_HOLDER=$ch")
  [ -n "$hs" ] && envu+=("LOOMWRIGHT_HOST_STATE_DIR=$hs")
  # the spawn markers (usage budget A5), also after every -u: a lane session's kind, and the COORDINATOR run's id —
  # lane.json's parent_run_id (_lane_ctx validated it), never the lane's own run id and never the launcher's env.
  # The lane's own phase sessions carry the same id (phase.sh _lanes_phase_marks reads the same lane.json)
  parent_run="$LN_PARENT"
  envu+=("LOOMWRIGHT_UNATTENDED=automate")
  envu+=("LOOMWRIGHT_RUN_ID=$parent_run")
  in=/dev/null
  if [ -n "$prompt" ]; then
    in="$LN_ROOT/$LN_LANE.stdin.json"
    jq -n -c --arg c "$prompt" '{type: "user", message: {role: "user", content: $c}}' > "$in" || return 1
  fi
  touch "$LN_LOG"; rm -f "$LN_DIED"
  off="$(wc -c < "$LN_LOG" | tr -d ' ')"
  # >>> spawn (the only process start; it writes nothing into the lane directory)
  LOOMWRIGHT_LANE_RUN_KIND=lane nohup bash "$SELF" _lane-run "$LN_DIR" "$LN_LOG" "$LN_DIED" "$in" -- \
    env "${envu[@]}" CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS=0 \
    LOOMWRIGHT_LANE_RESUME_PATH="${LN_RESUME_PATH:-}" claude "${flags[@]}" >> "$LN_LOG" 2>&1 &
  pid=$!; LN_SPAWN_PID="$pid"; LN_SPAWN_SID=""
  # <<< spawn
  st="$(ps -o lstart= -p "$pid" 2>/dev/null | _trim_ws)"
  _lt_set "$LN_TABLE" "$LN_LANE" 5 "$pid" 6 "$st" 8 launched 9 "$(now_utc)" 10 -
  # the launch lock is released only once a second caller's liveness check would see this process
  # (until nohup has exec'd the wrapper its command line is still this script's)
  i=0
  while [ "$i" -lt 25 ] && kill -0 "$pid" 2>/dev/null && ! lanes_proc_alive "$pid" "$st" "$LN_DIR"; do sleep 0.1; i=$((i + 1)); done
  _lanes_launch_unlock
  # process registry (af/39e), through _lanes_register; its --expect waits past nohup's exec itself. The _lane-run
  # wrapper is a WRAPPER KIND (proc-registry.sh header): this entry is the wrapper's, the wrapper registers its
  # session itself (LOOMWRIGHT_LANE_RUN_KIND above)
  _lanes_register --pid "$pid" --kind lane --purpose "_lane-run wrapper of lane $LN_LANE of $LN_PARENT $label" --lane "$LN_DIR" --run-id "$LN_RUN" --expect "_lane-run $LN_DIR " --stop-hint "kill -TERM $pid (the _lane-run wrapper TERMs its headless session, then the lane's phase session)"
  _lanes_sampler_ensure
  s="$(_lanes_await_init "$LN_LOG" "$off" "$pid")"
  [ -n "$s" ] && _lt_set "$LN_TABLE" "$LN_LANE" 7 "$s"
  LN_SPAWN_SID="$s"
  echo "lane-launch: launched $LN_LANE (pid $pid, session ${s:-unknown}) $label"
}

# _lanes_sampler_ensure — after a spawn, start the wave's fleet sampler with NO coordinator pid
# (`lane-sampler.sh --run-scoped`, detached, stderr appended to <primary>/.supervisor/automate/<parent>.sampler.log), for
# an N > 1 lane only (a single lane's lane.json carries single_lane: true). A host may wake the coordinator as a fresh
# session per step, so no coordinator pid outlives the wave (run automate-2026-12-09-005520, 2026-12-15: wave 7 was
# given run.lock's pid from 2026-12-10 and sampled nothing). The sampler keeps one per run and stops when no lane is
# live, so every spawn may ensure it. LOOMWRIGHT_LANES_SAMPLER names the script ('' ⇒ off). Fail-safe: never changes
# the launch.
_lanes_sampler_ensure() {
  local sp="${LOOMWRIGHT_LANES_SAMPLER-$HERE/lane-sampler.sh}"
  [ -n "$sp" ] && [ -f "$sp" ] || return 0
  [ "$(jq -r '.single_lane // false' "$LN_DIR/.supervisor/lane.json" 2>/dev/null)" = true ] && return 0
  ( nohup bash "$sp" --run-scoped --parent-run-id "$LN_PARENT" --root "$LN_PRIMARY" \
      </dev/null >/dev/null 2>>"$LN_PRIMARY/.supervisor/automate/$LN_PARENT.sampler.log" & ) >/dev/null 2>&1 || :
  return 0
}

# _lanes_run_prog <cmd...> — the basename of the program <cmd> finally execs, past a leading
# `env [-u NAME]... [NAME=VALUE]...` (the session registration's --expect substring).
_lanes_run_prog() {
  [ "${1:-}" = env ] || { printf '%s' "${1##*/}"; return 0; }
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in -u) shift; [ "$#" -gt 0 ] && shift ;; -*|*=*) shift ;; *) printf '%s' "${1##*/}"; return 0 ;; esac
  done
}
# _lane-run <lane_dir> <log> <died> <stdin> -- <cmd...> — the nohup wrapper (its argv carries the lane dir).
# LOOMWRIGHT_LANE_RUN_KIND (lane | phase, set by the launcher, never passed on to the session): the wrapper
# registers its background session in proc-registry.sh under that kind, owner = this wrapper (WRAPPER KINDS).
# A TERM (INT, HUP) is passed on to the session. A LANE wrapper that got one then ends the lane's phase sessions too
# (phase.sh _lanes_phases_end): they are detached, so the driver's end alone left them running and spending. Only
# after the driver has ended, so it cannot start another; and this wrapper still lives meanwhile, so no relaunch of
# the lane can start under it. A driver that ends any other way leaves its phase running: a resume picks it up.
# Limits: a driver that ignores the TERM keeps this wrapper waiting, its phase untouched, and a TERM in the instant the
# wrapper exits is lost; lane-remove --stop covers both. A phase whose recorded start time no longer reads the same (the
# machine changed time zone since) is not proven and runs on, with nothing said; lane-remove refuses, naming it.
lanes_run_wrapper() {
  local dir="$1" log="$2" died="$3" in="$4" off cp n rc=0 kind="${LOOMWRIGHT_LANE_RUN_KIND:-}" termed=0; shift 4; [ "${1:-}" = "--" ] && shift
  unset LOOMWRIGHT_LANE_RUN_KIND
  off="$(wc -c < "$log" 2>/dev/null | tr -d ' ')"; off="${off:-0}"
  cd "$dir" || exit 1
  "$@" < "$in" &
  cp=$!
  trap 'termed=1; kill -TERM "$cp" 2>/dev/null' TERM INT HUP
  # the session's own registry entry (_lanes_register), backgrounded so its bounded --expect wait never delays the
  # wait below; a lane's session is tied to the lane dir, a phase's to its checkout
  local -a ra=()
  case "$kind" in
    lane)  ra=(--lane "$dir" --purpose "headless session of the _lane-run wrapper $$ (lane $dir)") ;;
    phase) ra=(--repo "$dir" --purpose "headless phase session of the _lane-run wrapper $$ ($log)") ;;
  esac
  if [ "${#ra[@]}" -gt 0 ]; then
    _lanes_register --pid "$cp" --kind "$kind" --owner-pid "$$" "${ra[@]}" --expect "$(_lanes_run_prog "$@")" --stop-hint "kill -TERM $$ (its _lane-run wrapper passes the TERM on)" &
  fi
  wait "$cp"; rc=$?
  while kill -0 "$cp" 2>/dev/null; do wait "$cp"; rc=$?; done
  trap 'termed=1' TERM INT HUP   # the session is gone: its pid may be another process's by now
  # a COUNT, never a pipeline's exit status: under this script's `pipefail`, `tail | grep -q` exits 141 whenever
  # grep's first-match exit SIGPIPEs tail mid-stream (a result line followed by more output than a pipe holds),
  # which read as "no result line" — a false `.died` on a session that finished (wave 7, lane L22). `grep -c`
  # reads to EOF, so tail is never cut off, and the decision reads the number, not the pipe
  n="$(tail -c +"$((off + 1))" "$log" 2>/dev/null | grep -c '"type": *"result"')"
  case "$n" in ''|*[!0-9]*|0) printf 'died_at\t%s\nexit\t%s\n' "$(now_utc)" "$rc" > "$died" ;; esac
  [ "$kind:$termed" != lane:1 ] || ( _lane_ctx "$dir" && _lanes_phases_end "$LN_DIR" "$LN_RUN" ) >/dev/null 2>&1 </dev/null   # LANE-STOP-ENDS-PHASES
  exit "$rc"
}

# ==================================================================================================
# lane-launch <lane_dir> --owner-command '<cmd>' [--resume-run <run_id> [--owner-note-file <path>] | --continue] [--no-cheap] | --host-denied '<reason>'
lanes_launch() {
  local dir="" owner="" resume_run="" cont=0 denied="" denied_set=0 note_file="" note_set=0 why
  LN_NOTE_FILE=""; LN_NOTE_ID=""; LN_NOTE_PATH=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --owner-command) _lanes_need "$#" lane-launch "$1"; owner="$2"; shift 2 ;;
      --owner-note-file) _lanes_need "$#" lane-launch "$1"; note_file="$2"; note_set=1; shift 2 ;;
      --resume-run) _lanes_need "$#" lane-launch "$1"; resume_run="$2"; [ -n "$resume_run" ] || die "lane-launch: --resume-run needs a run id"; shift 2 ;;
      --continue) cont=1; shift ;;
      --no-cheap) LN_NO_CHEAP=1; shift ;;
      --without-gate-optout) LN_WITHOUT_OPTOUT=1; shift ;;
      --host-denied) _lanes_need "$#" lane-launch "$1"; denied="${2:-host denied the spawn}"; denied_set=1; shift 2 ;;
      *) [ -z "$dir" ] || die "lane-launch: unexpected argument '$1'"; dir="$1"; shift ;;
    esac
  done
  # an owner note (--owner-note-file): every refusal that is the NOTE's own is a NOTE_UNDELIVERED first line, exit 5,
  # before anything is locked, queued or spawned (_lanes_note_undelivered)
  if [ "$note_set" = 1 ]; then
    _lane_ctx "$dir" || { _lanes_note_undelivered "${dir:-<none>}" no_such_lane "not a lane (no valid .supervisor/lane.json)"; return 5; }
    # --host-denied is the host's refusal, not the note's: it keeps BLOCKED exit 3 below (then not_launched)
    if [ "$denied_set" != 1 ] && { [ -z "$resume_run" ] || [ "$cont" = 1 ]; }; then
      _lanes_note_undelivered "$LN_LANE" needs_resume_run "an owner note rides only on --resume-run <the lane's run_id>"; return 5
    fi
    [ "$denied_set" = 1 ] || why="$(_lanes_note_check "$note_file")" || { _lanes_note_undelivered "$LN_LANE" note_invalid "the note file $why"; return 5; }
    LN_NOTE_FILE="$note_file"
  fi
  [ "$note_set" = 1 ] || _lane_ctx "$dir" || die "lane-launch: refused — not a lane (no valid .supervisor/lane.json): ${dir:-<none>}"
  if [ "$denied_set" = 1 ]; then
    echo "lane-launch: BLOCKED — $LN_LANE — $denied — need the owner"
    _lt_set "$LN_TABLE" "$LN_LANE" 8 blocked_launch 10 "$denied"
    [ -n "$LN_NOTE_FILE" ] && _lanes_note_undelivered "$LN_LANE" not_launched "the launch did not start (exit 3, first line above)"
    return 3
  fi
  if ! _lanes_launch_lock; then
    echo "lane-launch: refused — $LN_LANE — $LN_LOCK_WHY"
    # nothing locked, queued or spawned; a note says so like every other refused launch (exit 1 kept)
    [ -n "$LN_NOTE_FILE" ] && _lanes_note_undelivered "$LN_LANE" not_launched "the launch did not start (exit 1, first line above)"
    return 1
  fi
  local rc res=0; { [ -n "$resume_run" ] || [ "$cont" = 1 ]; } && res=1
  if [ -n "$LN_NOTE_FILE" ]; then
    # the note's own undeliverable states, under the launch lock (so no launch starts in between): a live session
    # (it reads no resume, so the note would wait unread) and a finished run (nothing left to act on)
    if lanes_proc_alive "$(_lt_get "$LN_TABLE" "$LN_LANE" 5)" "$(_lt_get "$LN_TABLE" "$LN_LANE" 6)" "$LN_DIR"; then
      _lanes_note_undelivered "$LN_LANE" lane_running "a live session (pid $(_lt_get "$LN_TABLE" "$LN_LANE" 5)); answer its question, or send the note once it stops"
      _lanes_launch_unlock; return 5
    fi
    if [ "$(sed -n 's/^## Status: //p' "$LN_DIR/.supervisor/automate/$LN_RUN.md" 2>/dev/null | head -n 1)" = done ]; then
      _lanes_note_undelivered "$LN_LANE" run_done "run $LN_RUN reads ## Status: done; there is nothing left to act on"
      _lanes_launch_unlock; return 5
    fi
  fi
  _lanes_gate "$owner" "$res"; rc=$?
  [ "$rc" = 0 ] && { _lanes_launch_go "$resume_run" "$cont"; rc=$?; }
  _lanes_launch_unlock
  if [ -n "$LN_NOTE_FILE" ]; then
    if [ "$rc" = 0 ] && [ -n "$LN_NOTE_ID" ]; then
      echo "lane-launch: NOTE_QUEUED — $LN_LANE — $LN_NOTE_ID — the lane's driver records it and hands it to the lane on its --resume"
    elif [ "$rc" = 5 ]; then
      :   # the note's own refusal (_lanes_note_queue's scrub), already printed; nothing queued, nothing spawned
    else
      # nothing was started, so a queued note would be read by some later, unrelated resume: take it back
      [ -n "$LN_NOTE_PATH" ] && rm -f "$LN_NOTE_PATH" 2>/dev/null
      _lanes_note_undelivered "$LN_LANE" not_launched "the launch did not start (exit $rc, first line above)"
      [ "$rc" = 0 ] && rc=1
    fi
  fi
  return "$rc"
}

# ---- owner note (lane-launch --resume-run --owner-note-file <path>) ---------------------------------------------
# The one way to hand a lane that is not running a free-text instruction (an answer note reaches only a lane that
# asked). A FILE argument, never stdin: a host may refuse pipes. The note is checked before the lock, queued into the
# lane inbox (<lane>/.supervisor/inbox/owner-notes/<id>.json — the contract's Single-write list) only once the launch
# gate has passed, right before the spawn, and taken back when nothing started; the lane's own driver records it
# verbatim and consumes it once (automate-next-step.sh ns_owner_notes_take). Never an owner command, never executed.
LN_NOTE_FILE=""; LN_NOTE_ID=""; LN_NOTE_PATH=""
LN_NOTE_MAX=8192
# _lanes_note_undelivered <lane> <reason> <detail> — the caller-readable refusal line (exit 5 at the call site)
_lanes_note_undelivered() { echo "lane-launch: NOTE_UNDELIVERED — $1 — $2 — $3 — nothing queued; the note file is untouched"; }
# _lanes_note_check <path> — prints why it is not a note (return 1): unreadable, over the cap, a NUL byte, not UTF-8
# (jq's lossless round trip: an invalid byte comes back as U+FFFD), blank
_lanes_note_check() {
  local f="$1" n
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || { printf 'is not a readable file: %s' "${f:-<none>}"; return 1; }
  n="$(wc -c < "$f" | tr -d ' ')"
  case "$n" in ''|*[!0-9]*) printf 'could not be sized'; return 1 ;; esac
  [ "$n" -le "$LN_NOTE_MAX" ] || { printf 'is %s bytes, over the %s-byte cap' "$n" "$LN_NOTE_MAX"; return 1; }
  [ "$(tr -d '\000' < "$f" | wc -c | tr -d ' ')" = "$n" ] || { printf 'holds a NUL byte'; return 1; }
  jq -Rsj . < "$f" 2>/dev/null | cmp -s - "$f" || { printf 'is not UTF-8 text'; return 1; }
  grep -q '[^[:space:]]' "$f" 2>/dev/null || { printf 'is blank'; return 1; }
  return 0
}
# _lanes_note_queue — writes LN_NOTE_FILE as one inbox note for LN_RUN (tmp + mv: the driver never reads half a
# note; its glob skips the dot-named tmp); sets LN_NOTE_ID / LN_NOTE_PATH. Returns 1 when it cannot be written.
# Then the metadata scrub over the queued file (meta-sync.sh scrub, the lane's own allowlist): the driver copies the
# note verbatim into the run file, whose metadata push that scrub refuses whole (a home path, an e-mail, a token, a
# foreign repo slug) — so a note it would refuse is taken back here: NOTE_UNDELIVERED note_invalid, return 5. A scrub
# that cannot run (exit 1, no answer) refuses too: fail CLOSED.
_lanes_note_queue() {
  local d="$LN_DIR/.supervisor/inbox/owner-notes" id t lst out src
  id="note-$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N4 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  case "$id" in note-*Z-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) return 1 ;; esac
  mkdir -p "$d" 2>/dev/null || return 1
  t="$d/.$id.json.tmp.$$"
  { jq -n --rawfile n "$LN_NOTE_FILE" --arg id "$id" --arg r "$LN_RUN" --arg at "$(now_utc)" \
      '{schema_version: 1, id: $id, run_id: $r, note: $n, at: $at, via: "lane-launch --resume-run"}' > "$t" \
    && mv -f "$t" "$d/$id.json"; } 2>/dev/null || { rm -f "$t" 2>/dev/null; return 1; }
  LN_NOTE_PATH="$d/$id.json"
  lst="$LN_ROOT/$LN_LANE.note-scrub.$$"
  printf '.supervisor/inbox/owner-notes/%s.json
' "$id" > "$lst" 2>/dev/null || { rm -f "$LN_NOTE_PATH"; LN_NOTE_PATH=""; return 1; }
  out="$(bash "$META_SYNC" scrub --root "$LN_DIR" --paths-from "$lst" 2>&1 </dev/null)"; src=$?
  rm -f "$lst" 2>/dev/null
  if [ "$src" != 0 ]; then
    rm -f "$LN_NOTE_PATH" 2>/dev/null; LN_NOTE_PATH=""
    if [ "$src" = 2 ]; then
      _lanes_note_undelivered "$LN_LANE" note_invalid "the metadata scrub refuses its text ($(printf '%s
' "$out" | sed -n 's/^meta_sync: scrub-hit [^:]*:[^:]*: //p' | head -n 1)); the lane's run file could not be pushed with it"
    else
      _lanes_note_undelivered "$LN_LANE" note_invalid "the metadata scrub could not check it (meta-sync.sh scrub exited $src)"
    fi
    return 5
  fi
  LN_NOTE_ID="$id"
}

# _lanes_cheap_flag — ` --cheap` when the lane's lane.json carries `"cheap": true` (lane-create --cheap), else
# nothing: the flag every `/loomwright:automate` command this file sends a lane (launch and both --resume-run
# forms) carries, read from the lane's own record so a resume never depends on the coordinator re-passing it.
# The continue and answer-resume spawns send no new command (the session's own carries it) — and the in-lane
# driver reads the same record (automate-next-step.sh), ignoring a --cheap in the command its session received;
# `lane-launch --no-cheap` removes it (_lanes_cheap_clear).
_lanes_cheap_flag() {
  jq -e '.cheap == true' "$LN_DIR/.supervisor/lane.json" >/dev/null 2>&1 && printf ' --cheap'
  return 0
}
# _lanes_cheap_clear — `lane-launch --no-cheap` (the coordinator resumed with --no-cheap): drops `cheap` from the lane's
# lane.json (jq to a temp file, then mv -f). Called under the launch lock by each launch form only once its own
# refusals (the gate, the own-run check, the form's preconditions) have passed and before anything is spawned — a
# refused launch leaves lane.json as it was — so the command it sends carries no --cheap and the in-lane driver's
# next call reads full cost. No key ⇒ the file is left untouched. Returns 1 when the rewrite fails (the caller
# refuses the launch: a lane must never run on a profile it was told to drop).
LN_NO_CHEAP=0
_lanes_cheap_clear() {
  local f="$LN_DIR/.supervisor/lane.json"
  [ "$LN_NO_CHEAP" = 1 ] || return 0
  jq -e 'has("cheap")' "$f" >/dev/null 2>&1 || return 0
  { jq 'del(.cheap)' "$f" > "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; } 2>/dev/null || { rm -f "$f.tmp.$$" 2>/dev/null; return 1; }
  echo "lane-launch: $LN_LANE — cheap removed from lane.json (--no-cheap)"
}
# _lanes_cheap_ready — the --no-cheap clear, then LN_CH = the --cheap suffix the spawned command carries; 1 ⇒ refused
_lanes_cheap_ready() {
  _lanes_cheap_clear || { echo "lane-launch: refused — $LN_LANE — cannot remove cheap from lane.json (--no-cheap)"; return 1; }
  LN_CH="$(_lanes_cheap_flag)"
}

# _lanes_launch_go <resume_run|''> <continue 0|1> — the launch proper (caller holds the launch lock).
_lanes_launch_go() {
  local resume_run="$1" cont="$2" ch
  if [ -n "$resume_run" ]; then
    [ "$resume_run" = "$LN_RUN" ] || { echo "lane-launch: refused — $LN_LANE resumes only its own run ($LN_RUN), not '$resume_run'"; return 1; }
    [ -f "$LN_DIR/.supervisor/automate/$LN_RUN.md" ] || { echo "lane-launch: refused — no run file $LN_RUN.md in $LN_LANE"; return 1; }
    _lanes_cheap_ready || return 1; ch="$LN_CH"
    # a resume after a --continue that left the step unrun: marked, so the same outcome again goes to the owner
    if _lanes_continue_unrun "$LN_DIR" "$LN_RUN" && [ "$(sed -n 2p "$LN_DIR.continued")" != resume-run ]; then
      printf 'resume-run\n' >> "$LN_DIR.continued"
    fi
    if [ -n "$LN_NOTE_FILE" ]; then
      _lanes_note_queue; case $? in 0) ;; 5) return 5 ;; *) echo "lane-launch: refused — $LN_LANE — cannot write the owner note into $LN_LANE's inbox"; return 1 ;; esac
    fi
    # F4: resume the lane's LAST session, so its own run.lock (session-id re-entrant) never stalls the
    # resume of a lane that died after its PICK took the lock. A fresh session is the fallback only
    # when no session is recorded, or the resume of it exited at once with no session (`claude
    # --resume` refused it). The coordinator never writes the lane's run file or lock: the lane's
    # engine records the path from LOOMWRIGHT_LANE_RESUME_PATH on entry.
    local rsid; rsid="$(_lanes_session_id)"
    if [ -n "$rsid" ]; then
      LN_RESUME_PATH="session $rsid"
      _lanes_spawn "/loomwright:automate --resume $LN_RUN$ch" "$rsid" "(resume $LN_RUN in its last session $rsid)" || return 1
      if [ -n "$LN_SPAWN_SID" ] || kill -0 "$LN_SPAWN_PID" 2>/dev/null; then return 0; fi
      echo "lane-launch: $LN_LANE — session $rsid could not be resumed (exited with no session); falling back to a fresh session"
      _lanes_launch_lock || { echo "lane-launch: refused — $LN_LANE — $LN_LOCK_WHY"; return 1; }
      if lanes_proc_alive "$(_lt_get "$LN_TABLE" "$LN_LANE" 5)" "$(_lt_get "$LN_TABLE" "$LN_LANE" 6)" "$LN_DIR"; then
        echo "lane-launch: refused — $LN_LANE — already running (pid $(_lt_get "$LN_TABLE" "$LN_LANE" 5))"; return 1
      fi
      LN_RESUME_PATH="fresh session (last session $rsid not resumable)"
    else
      LN_RESUME_PATH="fresh session (no recorded session)"
    fi
    _lanes_spawn "/loomwright:automate --resume $LN_RUN$ch" "" "(resume $LN_RUN in a fresh session)"
  elif [ "$cont" = 1 ]; then
    # a deliberate no-PR stop has nothing to continue: the resumed session would only re-read the same park
    if [ "$(_lanes_runfile_fields "$LN_DIR/.supervisor/automate/$LN_RUN.md" | cut -f2)" = no_pr_stop ]; then
      echo "lane-launch: refused — $LN_LANE is parked no_pr_stop ($(_lanes_no_pr_stop_cause "$LN_DIR/.supervisor/automate/$LN_RUN.md")) — the owner refines the requirement, then lane-scope-decide $LN_LANE defer | drop"; return 1
    fi
    # a pass its driver stopped: the resumed session would only re-read that stop (_lanes_driver_stopped)
    if _lanes_driver_stopped "$LN_DIR" "$LN_RUN"; then
      echo "lane-launch: refused — $LN_LANE — $(_lanes_stopped_reason "$LN_DIR/.supervisor/automate/$LN_RUN.md" "$LN_RUN" "$(_lanes_dash "$(_lanes_runfile_fields "$LN_DIR/.supervisor/automate/$LN_RUN.md" | cut -f3)")")"; return 1
    fi
    # a --continue that already left the driver's pending step unrun: another would do the same (_lanes_continue_unrun)
    if _lanes_continue_unrun "$LN_DIR" "$LN_RUN"; then
      echo "lane-launch: refused — $LN_LANE — $(_lanes_continue_unrun_reason "$LN_DIR" "$LN_RUN")"; return 1
    fi
    local sid; sid="$(_lanes_session_id)"
    [ -n "$sid" ] || { echo "lane-launch: refused — $LN_LANE has no recorded session to continue"; return 1; }
    _lanes_cheap_ready || return 1
    # record what the driver asked for when this --continue was sent; unchanged at the next stall ⇒ --resume-run
    _lanes_continue_sig "$LN_DIR" "$LN_RUN" > "$LN_DIR.continued" 2>/dev/null || rm -f "$LN_DIR.continued"
    _lanes_spawn "$LANE_CONTINUE_MSG" "$sid" "(continue)" || { rm -f "$LN_DIR.continued"; return 1; }
  else
    [ -s "$LN_DIR/.supervisor/lane-backlog.md" ] || { echo "lane-launch: refused — $LN_LANE has no backlog (setup incomplete)"; return 1; }
    jq -e '[.hooks.PreToolUse[]?.hooks[]?.command] | any(test("automate-lanes.sh\" relay-hook"))' \
      "$LN_DIR/.claude/settings.local.json" >/dev/null 2>&1 \
      || { echo "lane-launch: refused — $LN_LANE has no relay hook (a lane never runs without its question channel)"; return 1; }
    _lanes_optout_record \
      || { echo "lane-launch: refused — $LN_LANE — cannot record the gate opt-out fact ($(_lanes_optout_file)); a resume could not detect it"; return 1; }
    _lanes_cheap_ready || return 1; ch="$LN_CH"
    # repo-relative, never "$LN_DIR/…": the session runs with the lane dir as cwd (_lane-run cd's there), and the
    # argument is copied onto the run file's `## Source` line, which meta-sync's home_path scrub refuses absolute
    _lanes_spawn "/loomwright:automate --backlog .supervisor/lane-backlog.md$ch" "" "(launch)"
  fi
}

# _lanes_session_id — the lane table's session id, else the newest `system/init` in the stream log.
_lanes_session_id() {
  local s; s="$(_lt_get "$LN_TABLE" "$LN_LANE" 7)"
  [ -n "$s" ] || s="$(grep '^{' "$LN_LOG" 2>/dev/null | jq -r -R 'fromjson? | select(.type == "system" and .subtype == "init") | .session_id // empty' 2>/dev/null | tail -1)"
  printf '%s' "$s"
}

_lanes_last_result() { grep '^{' "$1" 2>/dev/null | jq -c -R 'fromjson? | select(.type == "result")' 2>/dev/null | tail -1; }

