declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# ---- MC: the connector set of phase and lane sessions (phase-lane-sessions-strict-mcp) -------------------------
# Every headless session the launcher starts — a lane (lane-launch) and a phase (phase-launch) — carries the
# strict-connector flag; the checkout's `.supervisor/config.json` phase_mcp_servers names the `.mcp.json` connectors
# passed inline (absent / [] ⇒ none). A name missing from `.mcp.json` is noted in the session's stream log and on the
# launch output, and the session still starts; a malformed setting refuses the launch by name with no process. One
# fresh parent run with one lane: the lane clone is also the phase checkout (its run file sits inside it, as in part
# 06), so one config.json / .mcp.json pair drives both launchers. argv is read word by word from the stub's
# STUB_ARGV_LOG (NUL-separated), never from the bracketed ARGS line. One mutation control per Pin mutations row.
: "${MUT:=$T/mut}"; mkdir -p "$MUT"   # $MUT: part 01's mutant dir
PARENTM=automate-2026-12-03-100000; RFM="$P/.supervisor/automate/$PARENTM.md"
printf '# Automate Run: %s\n\n## Progress\n' "$PARENTM" > "$RFM"
run lane-create "$RFM" "$(tal_item 1)" 1 --parallel 2 >/dev/null
LM="$T/work/primary-lanes/$PARENTM/L1"; LMLOG="$T/work/primary-lanes/$PARENTM/L1.stream.log"
RFML="$LM/.supervisor/automate/$PARENTM-L1.md"; mkdir -p "$(dirname "$RFML")"
printf '# Automate Run: %s-L1 — reqs/a.md\n\n## Progress\n' "$PARENTM" > "$RFML"
PHM="$LM/.supervisor/automate/$PARENTM-L1.phase/supervisor"; PHMSC="$LM/.supervisor/automate/$PARENTM-L1.supervisor-result.md"
MCOWN='/automate --resume'; MC_ARGV="$T/mc.argv"; MCCF="$LM/.supervisor/config.json"; MCMJ="$LM/.mcp.json"
check "MC0 fixture: a fresh lane with its own config.json, no .mcp.json yet" \
  "$([ -s "$LM/.supervisor/lane.json" ] && [ -s "$MCCF" ] && [ ! -e "$MCMJ" ] && echo ok)" ok
DBDEF='{"command":"db-server","args":["--port","5432"],"env":{"DB_URL":"${DB_URL}"}}'
jq -n --argjson db "$DBDEF" '{mcpServers: {db: $db, other: {command: "other-server"}}}' > "$T/mc.mcp.json"

# mc_cfg <json|-> — the lane's config.json (`-` ⇒ the copy lane-create made, with no phase_mcp_servers key)
mc_cfg() { if [ "$1" = - ]; then printf '{"auto_review": true, "x": [1, 2]}\n'; else printf '%s\n' "$1"; fi > "$MCCF"; }
# mc_lane [<launcher>] / mc_phase [<launcher>] — one launch (the entry point, or a mutant) with argv captured, waited
# out; output and rc in MC_OUT / MC_RC. The phase leg's stub session ends at its result line (default stub mode).
mc_lane() {
  rm -f "$MC_ARGV"
  MC_OUT="$(STUB_ARGV_LOG="$MC_ARGV" LOOMWRIGHT_LANE_RECHECK_S=0 bash "${1:-$S}" lane-launch "$LM" --owner-command "$OWN" 2>&1)"; MC_RC=$?
  wait_gone "$LM"
}
mc_phase() {
  rm -f "$MC_ARGV"
  MC_OUT="$(STUB_ARGV_LOG="$MC_ARGV" bash "${1:-$S}" phase-launch "$RFML" supervisor --owner-command "$MCOWN" --coordinator-session sess-coord -- '/loomwright:supervisor job: x' 2>&1)"; MC_RC=$?
  wait_gone "$LM"
}
# mc_word <flag> <k> — the k-th argv word after the first <flag> (k = 0: the flag itself); `<none>` when <flag> is
# absent, `<end>` when argv ends first. mc_count <word> — how many argv words equal <word>.
mc_word() {
  [ -s "$MC_ARGV" ] || { printf '<no-argv>'; return 0; }
  local w i=-1
  while IFS= read -r -d '' w; do
    if [ "$i" -ge 0 ]; then i=$((i + 1)); [ "$i" -eq "$2" ] && { printf '%s' "$w"; return 0; }
    elif [ "$w" = "$1" ]; then i=0; [ "$2" = 0 ] && { printf '%s' "$w"; return 0; }; fi
  done < "$MC_ARGV"
  if [ "$i" -ge 0 ]; then printf '<end>'; else printf '<none>'; fi
}
mc_count() { [ -s "$MC_ARGV" ] || { printf '0'; return 0; }; tr '\0' '\n' < "$MC_ARGV" | grep -cxF -- "$1" | tr -d ' '; }
# mc_shape — `<strict count>:<connector-set count>` for the last launch's argv
mc_shape() { printf '%s:%s' "$(mc_count --strict-mcp-config)" "$(mc_count --mcp-config)"; }
# mc_built <name> <literal> — the bundle line count of <literal> is exactly 1 (the pin's "one code line"), and the
# mutant written by the caller to $MUT/<name> differs from $SB and parses
mc_built() { [ "$(grep -cF -- "$2" "$SB" | tr -d ' ')" = 1 ] && [ -s "$MUT/$1" ] && ! cmp -s "$SB" "$MUT/$1" && bash -n "$MUT/$1"; }

# MC1-MC2 (AC1, AC4): no setting ⇒ strict, no connector set — a lane and a phase, the phase run to its result
mc_cfg -; n0="$(claude_calls)"
mc_lane
check "MC1 lane, no setting: launched (exit 0), one process" "$MC_RC:$(( $(claude_calls) - n0 ))" "0:1"
check "MC1b lane argv: the strict-connector flag once, no connector set" "$(mc_shape)" "1:0"
n0="$(claude_calls)"; mc_phase
check "MC2 phase, no setting: launched (exit 0), one process" "$MC_RC:$(( $(claude_calls) - n0 ))" "0:1"
check "MC2b phase argv: the strict-connector flag once, no connector set" "$(mc_shape)" "1:0"
printf 'SUPERVISOR_RESULT:\n  task_id: mc\n' > "$PHMSC"   # the stub session's own result block
check "MC2c phase-wait ⇒ done (the stub's result line reached)" "$(run phase-wait "$RFML" supervisor --timeout 10; echo "rc=$?")" \
  "phase-wait: done — session sess-123 result $PHMSC
rc=0"
# MC3 (AC4): `[]` is the empty set too
mc_cfg '{"auto_review": true, "phase_mcp_servers": []}'
mc_lane; check "MC3 lane, phase_mcp_servers []: launched, strict, no connector set" "$MC_RC:$(mc_shape)" "0:1:0"
mc_phase; check "MC3b phase, phase_mcp_servers []: launched, strict, no connector set" "$MC_RC:$(mc_shape)" "0:1:0"
printf 'SUPERVISOR_RESULT:\n  task_id: mc\n' > "$PHMSC"
check "MC3c … and phase-wait ⇒ done" "$(run phase-wait "$RFML" supervisor --timeout 10 | cut -d' ' -f1-3)" "phase-wait: done —"

# MC4-MC5 (AC2): ["db"] with db + other in .mcp.json ⇒ exactly db, inline, followed by another flag
cp "$T/mc.mcp.json" "$MCMJ"; mc_cfg '{"phase_mcp_servers": ["db"]}'
for who in lane phase; do
  "mc_$who"
  check "MC4 $who, [\"db\"]: launched, strict once, one connector set" "$MC_RC:$(mc_shape)" "0:1:1"
  check "MC4b $who: the connector set holds exactly db" "$(mc_word --mcp-config 1 | jq -c '.mcpServers | keys' 2>&1)" '["db"]'
  check "MC4c $who: … with .mcp.json's own db definition" "$(mc_word --mcp-config 1 | jq -c '.mcpServers.db' 2>&1)" "$(jq -c . <<<"$DBDEF")"
  check "MC4d $who: the word after the connector set's value is a flag (the variadic value swallows nothing)" \
    "$(mc_word --mcp-config 2)" "--permission-prompt-tool"
done
# MC5 (AC5): a name missing from .mcp.json ⇒ noted in the stream log and on the output; the session still starts
MCNOTE='launch: mcp_connector_missing ghost (not in .mcp.json)'
mc_cfg '{"phase_mcp_servers": ["ghost"]}'
n0="$(claude_calls)"; mc_lane
check "MC5 lane, [\"ghost\"]: launched (exit 0), one process, strict, no connector set" "$MC_RC:$(( $(claude_calls) - n0 )):$(mc_shape)" "0:1:1:0"
check "MC5b lane: the launch output carries the note" "$(printf '%s\n' "$MC_OUT" | grep -cxF "$MCNOTE" | tr -d ' ')" 1
check "MC5c lane: the lane's stream log carries the note" "$(grep -cxF "$MCNOTE" "$LMLOG" | tr -d ' ')" 1
n0="$(claude_calls)"; mc_phase
check "MC5d phase, [\"ghost\"]: launched (exit 0), one process, strict, no connector set" "$MC_RC:$(( $(claude_calls) - n0 )):$(mc_shape)" "0:1:1:0"
check "MC5e phase: the launch output carries the note" "$(printf '%s\n' "$MC_OUT" | grep -cxF "$MCNOTE" | tr -d ' ')" 1
check "MC5f phase: the phase dir's stream.log carries the note, before the recorded offset" \
  "$(grep -cxF "$MCNOTE" "$PHM/stream.log" | tr -d ' '):$(head -c "$(cat "$PHM/offset")" "$PHM/stream.log" | grep -cxF "$MCNOTE" | tr -d ' ')" "1:1"
printf 'SUPERVISOR_RESULT:\n  task_id: mc\n' > "$PHMSC"
check "MC5g … the note is no stream-json line: phase-wait still reads done" "$(run phase-wait "$RFML" supervisor --timeout 10 | cut -d' ' -f1-3)" "phase-wait: done —"
mc_cfg '{"phase_mcp_servers": ["db", "ghost"]}'
mc_lane
check "MC5h lane, [\"db\",\"ghost\"]: db passed, ghost noted" \
  "$MC_RC:$(mc_word --mcp-config 1 | jq -c '.mcpServers | keys' 2>&1):$(printf '%s\n' "$MC_OUT" | grep -cxF "$MCNOTE" | tr -d ' ')" '0:["db"]:1'
rm -f "$MCMJ"; mc_cfg '{"phase_mcp_servers": ["db"]}'
mc_lane
check "MC5i no .mcp.json at all ⇒ not malformed: launched, db noted missing, no connector set" \
  "$MC_RC:$(mc_shape):$(printf '%s\n' "$MC_OUT" | grep -cxF 'launch: mcp_connector_missing db (not in .mcp.json)' | tr -d ' ')" "0:1:0:1"

# MC6 (AC6): a malformed setting ⇒ refused by name, exit 1, no process — for a phase and a lane
cp "$T/mc.mcp.json" "$MCMJ"
mc_refused() {   # <leg> <config.json text> <detail>
  local who n want
  printf '%s\n' "$2" > "$MCCF"
  for who in lane phase; do
    n="$(claude_calls)"; "mc_$who"
    case "$who" in lane) want="lane-launch: refused — L1 — mcp_setting_malformed: $3" ;; *) want="phase-launch: refused — supervisor — mcp_setting_malformed: $3" ;; esac
    check "$1 $who: exit 1, no process" "$MC_RC:$(( $(claude_calls) - n ))" "1:0"
    has "$1 $who: refused by name" "$MC_OUT" "$want"
  done
}
mc_refused "MC6 \"db\" (a string)" '{"phase_mcp_servers": "db"}' "phase_mcp_servers is a string, not an array of names"
mc_refused "MC6b [1]" '{"phase_mcp_servers": [1]}' "phase_mcp_servers entry 1 is not a name ([A-Za-z0-9_.-]+)"
mc_refused "MC6c [\"bad name\"]" '{"phase_mcp_servers": ["bad name"]}' 'phase_mcp_servers entry "bad name" is not a name ([A-Za-z0-9_.-]+)'
mc_refused "MC6d config.json not JSON" '{"phase_mcp_servers": [' "config.json is not readable JSON"
mc_refused "MC6e config.json an array" '["db"]' "config.json is not one JSON object"
mc_refused "MC6h phase_mcp_servers null" '{"phase_mcp_servers": null}' "phase_mcp_servers is a null, not an array of names"
# a trailing newline is not a name: the whole string is matched (Oniguruma's $ alone would admit "db\n")
mc_refused "MC6i [\"db\\n\"]" '{"phase_mcp_servers": ["db\n"]}' 'phase_mcp_servers entry "db\n" is not a name ([A-Za-z0-9_.-]+)'
mc_refused "MC6j [\"db\\n\",\"other\"]" '{"phase_mcp_servers": ["db\n", "other"]}' 'phase_mcp_servers entry "db\n" is not a name ([A-Za-z0-9_.-]+)'
printf '{"mcpServers": {' > "$MCMJ"
mc_refused "MC6f names requested, .mcp.json not JSON" '{"phase_mcp_servers": ["db"]}' ".mcp.json is not readable JSON"
mc_cfg '{"phase_mcp_servers": []}'; n0="$(claude_calls)"; mc_lane
check "MC6g … an unreadable .mcp.json with NO name requested is never read: launched" "$MC_RC:$(( $(claude_calls) - n0 )):$(mc_shape)" "0:1:1:0"
printf '[]\n' > "$MCMJ"
mc_refused "MC6k .mcp.json an array" '{"phase_mcp_servers": ["db"]}' ".mcp.json is not one JSON object"
printf '{"mcpServers": []}\n' > "$MCMJ"
mc_refused "MC6l .mcp.json mcpServers an array" '{"phase_mcp_servers": ["db"]}' ".mcp.json mcpServers is not an object"
printf '{"mcpServers": {"db": "str"}}\n' > "$MCMJ"
mc_refused "MC6m .mcp.json mcpServers.db a string" '{"phase_mcp_servers": ["db"]}' ".mcp.json mcpServers.db is not an object"
cp "$T/mc.mcp.json" "$MCMJ"

# ---- mutation controls: one per Pin mutations row (each mutant is a bundle copy, run through the same leg) ------
# row 1 (AC1): the strict-connector flag deleted ⇒ MC1b's shape goes red
grep -vF -- '--strict-mcp-config' "$SB" > "$MUT/lanes-mc1.sh"
if mc_built lanes-mc1.sh '--strict-mcp-config'; then
  mc_cfg -; mc_lane "$MUT/lanes-mc1.sh"
  check "MC7 mutation (strict-connector flag deleted) ⇒ the lane argv lacks it (MC1b red)" "$MC_RC:$(mc_shape)" "0:0:0"
else bad "MC7 mutant not built (literal not on exactly one line, unchanged, or bash -n failed)"; fi
# row 2 (AC2): the connector-set flag deleted ⇒ MC4b red
grep -vF -- '--mcp-config' "$SB" > "$MUT/lanes-mc2.sh"
if mc_built lanes-mc2.sh '--mcp-config'; then
  mc_cfg '{"phase_mcp_servers": ["db"]}'; mc_lane "$MUT/lanes-mc2.sh"
  check "MC7b mutation (connector-set flag deleted) ⇒ no db set reaches the lane (MC4b red)" "$MC_RC:$(mc_shape):$(mc_word --mcp-config 1)" "0:1:0:<none>"
else bad "MC7b mutant not built"; fi
# row 3 (AC4): the empty-set branch also passes an empty connector set ⇒ MC1b / MC3 red
awk 'index($0, "LN_FLAGS+=(--mcp-config") { sub(/; fi$/, "; else LN_FLAGS+=(--mcp-config '"'"'{\"mcpServers\":{}}'"'"'); fi") } { print }' "$SB" > "$MUT/lanes-mc3.sh"
if mc_built lanes-mc3.sh 'LN_FLAGS+=(--mcp-config "$LN_MCP"); fi'; then
  mc_cfg -; mc_lane "$MUT/lanes-mc3.sh"
  check "MC7c mutation (empty-set branch passes {\"mcpServers\":{}}) ⇒ an absent setting carries a connector set (MC1b red)" "$MC_RC:$(mc_shape)" "0:1:1"
else bad "MC7c mutant not built"; fi
# row 4 (AC2, variadic guard): the connector flags moved to the END of the list ⇒ MC4d red (the lane appends nothing after)
awk 'index($0, "LN_FLAGS+=(--strict-mcp-config)") || index($0, "LN_FLAGS+=(--mcp-config") { held = held $0 "\n"; next }
     { print } index($0, "--plugin-dir \"$PLUGIN_ROOT\" --append-system-prompt \"$LANE_SYS\")") { printf "%s", held; held = "" }' "$SB" > "$MUT/lanes-mc4.sh"
if mc_built lanes-mc4.sh 'LN_FLAGS+=(--strict-mcp-config)'; then
  mc_cfg '{"phase_mcp_servers": ["db"]}'; mc_lane "$MUT/lanes-mc4.sh"
  check "MC7d mutation (connector flags moved to the end) ⇒ nothing follows the set's value (MC4d red)" "$MC_RC:$(mc_word --mcp-config 2)" "0:<end>"
else bad "MC7d mutant not built"; fi
# row 5 (AC5): the note line deleted ⇒ MC5b / MC5c red
grep -vF 'mcp_connector_missing' "$SB" > "$MUT/lanes-mc5.sh"
if mc_built lanes-mc5.sh 'mcp_connector_missing'; then
  mc_cfg '{"phase_mcp_servers": ["ghost"]}'; : > "$LMLOG"; mc_lane "$MUT/lanes-mc5.sh"
  check "MC7e mutation (missing-name note deleted) ⇒ neither the output nor the lane log carries it (MC5b/MC5c red)" \
    "$MC_RC:$(printf '%s\n' "$MC_OUT" | grep -cF 'mcp_connector_missing' | tr -d ' '):$(grep -cF 'mcp_connector_missing' "$LMLOG" | tr -d ' ')" "0:0:0"
else bad "MC7e mutant not built"; fi
# row 6 (AC6): the refusal line deleted ⇒ a malformed setting starts a process (MC6 red)
grep -vF 'mcp_setting_malformed' "$SB" > "$MUT/lanes-mc6.sh"
if mc_built lanes-mc6.sh 'mcp_setting_malformed'; then
  mc_cfg '{"phase_mcp_servers": "db"}'; n0="$(claude_calls)"; mc_lane "$MUT/lanes-mc6.sh"
  check "MC7f mutation (malformed refusal deleted) ⇒ the malformed setting starts a process (MC6 red)" "$MC_RC:$(( $(claude_calls) - n0 ))" "0:1"
else bad "MC7f mutant not built"; fi

# MC8 (AC5, a lane-launch consumer): a scope re-gate relaunch through the REAL launcher — no LOOMWRIGHT_LANES_SCOPE_LAUNCH
# seam — of a held lane whose config.json names a connector missing from .mcp.json. lane-launch prints the note BEFORE
# its outcome line, and lane-scope-decide's relaunch line must carry the outcome (pid, session), never the note.
mc_hold() {   # the lane's run file rewritten as held at the scope re-gate (pause_reason scope_hold)
  printf '# Automate Run: %s-L1\n\n## Status: paused\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: reqs/a.md | status: running | pr: null | branch: null\n- pause_reason: scope_hold\n\n## Progress\n- 2026-12-03T10:00:00Z picked reqs/a.md\n- 2026-12-03T10:05:01Z scope_hold — held before the Supervisor phase\n' "$PARENTM" > "$RFML"
}
mc_decide() {   # [<entry>] — lane-scope-decide continue (the owner's AUT-OVERLAP answer) on the held lane, waited out
  MC_OUT="$(LOOMWRIGHT_LANE_RECHECK_S=0 bash "${1:-$S}" lane-scope-decide "$LM" continue --gate AUT-OVERLAP --owner-command "$OWN" 2>&1)"; MC_RC=$?
  wait_gone "$LM"
}
mc_relaunch() { printf '%s\n' "$MC_OUT" | sed -n 's/^lane-scope-decide: relaunch — //p'; }
mc_cfg '{"phase_mcp_servers": ["ghost"]}'; mc_hold; : > "$LMLOG"; n0="$(claude_calls)"; mc_decide
check "MC8 scope re-gate continue, [\"ghost\"], the real launcher: released (exit 0), one process, the note in the lane log" \
  "$MC_RC:$(( $(claude_calls) - n0 )):$(grep -cxF "$MCNOTE" "$LMLOG" | tr -d ' ')" "0:1:1"
case "$(mc_relaunch)" in
  "lane-launch: launched L1 (pid "*", session "*") (continue)") ok "MC8b the relaunch line is lane-launch's outcome (pid, session), never the missing-connector note" ;;
  *) bad "MC8b the relaunch line is lane-launch's outcome" "$MC_OUT" ;;
esac
# mutation control: the outcome pick deleted (back to the first non-empty line) ⇒ the relaunch line is the note (MC8b red)
MC8LIT='o == "" && index($0, "lane-launch: ") == 1 { o = $0 } '
awk -v a="$MC8LIT" '{ i = index($0, a); if (i) $0 = substr($0, 1, i - 1) substr($0, i + length(a)) } { print }' "$SB" > "$MUT/lanes-mc8.sh"
if mc_built lanes-mc8.sh "$MC8LIT"; then
  mc_hold; mc_decide "$MUT/lanes-mc8.sh"
  check "MC8c mutation (outcome pick deleted) ⇒ the relaunch line is the note (MC8b red)" "$MC_RC:$(mc_relaunch)" "0:$MCNOTE"
else bad "MC8c mutant not built"; fi
mc_cfg -; rm -f "$MCMJ" "$MC_ARGV"
