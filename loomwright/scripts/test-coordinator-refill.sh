#!/usr/bin/env bash
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
# test-coordinator-refill.sh — hermetic self-tests for the per-PR refill a coordinator owes after a lane closes out:
# `lane-fill --starts` (automate-lanes.d/fill.sh), fleet-closeout's `refill —` line (automate-lanes.d/wave.sh) and
# guard-lane-wait-armed.sh's REFILL DUE Stop block.
#
# The live case (run automate-2026-12-17-202218, vikashruhilgit/loomwright, --parallel 5, wave_mode: off, LW 18.29.0
# and 18.31.0, 2026-12-19): the owner merged L5's PR #1252 at 06:49:21Z; Studio resumed the coordinator; it ran
# fleet-closeout, read `waiting — lane(s) not removed yet: L6, L7 (re-run fleet-closeout on the next --resume)` as the
# last word, relaunched L7, re-armed lane-wait and ended. Six more woken turns did the same (06:51Z–07:19Z), and the
# L6 merge at 15:52Z again (18.31.0). No turn ran lane-fill, so 2 of 5 lanes ran while archive-approved/02 could start.
# Fixture: fixtures/refill-due-202218/ — that run's Run Config and Queue as of 06:51:16Z (L5's item checked off), each
# queued item's own `## Depends on` and `## Touches` copied verbatim, and the lane-status --json state of that moment
# (L1–L5 removed, L6 and L7 running), read through the LOOMWRIGHT_LANES_FILL_STATUS seam. The planner is the real one.
#
# Groups: R lane-fill --starts · C fleet-closeout's refill line · G the Stop guard's block · A its allow cases.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$HERE/automate-lanes.sh"; H="$HERE/guard-lane-wait-armed.sh"; FX="$HERE/fixtures/refill-due-202218"
T="$(mktemp -d)" && T="$(cd "$T" && pwd -P)" && [ -n "$T" ] && [ -d "$T" ] || { echo "FAIL - mktemp -d failed"; exit 1; }
trap 'rm -rf "$T"' EXIT

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "missing [$3] in [$(printf '%s' "$2" | head -c 600)]" ;; esac; }
hasnt() { case "$2" in *"$3"*) bad "$1" "unexpected [$3] in [$(printf '%s' "$2" | head -c 600)]" ;; *) ok "$1" ;; esac; }

export HOME="$T/home"; mkdir -p "$HOME"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GIT_CONFIG_NOSYSTEM=1
unset CLAUDE_PLUGIN_ROOT LOOMWRIGHT_ROOT CLAUDE_PROJECT_DIR LOOMWRIGHT_LANES_HELPERS
printf '#!/usr/bin/env bash\necho off\n' > "$T/setup-memory.sh"; chmod +x "$T/setup-memory.sh"
export LOOMWRIGHT_LANES_SETUP_MEMORY="$T/setup-memory.sh"   # metadata mode off: fleet-closeout pulls nothing

RUN=automate-2026-12-17-202218; ITEM2=.supervisor/requirements/archive-approved/02-telemetry-privacy-list-catches-every-github-token-prefix.md
ORIGIN="$T/origin.git"; P="$T/work/loomwright"; AD="$P/.supervisor/automate"; RF="$AD/$RUN.md"; TABLE="$AD/$RUN.lanes"
git init -q --bare "$ORIGIN"; git --git-dir="$ORIGIN" symbolic-ref HEAD refs/heads/main
git init -q "$P"; git -C "$P" checkout -q -b main
printf '.supervisor/*\n' > "$P/.gitignore"; git -C "$P" add -A; git -C "$P" commit -qm init
git -C "$P" remote add origin "$ORIGIN"; git -C "$P" push -q -u origin main 2>/dev/null
mkdir -p "$AD"; cp -R "$FX/requirements" "$P/.supervisor/requirements"
DOC="$FX/lane-status-065116.json"
# reset — the run file and the lane table as of 06:51:16Z (L1–L5 removed; L6 and L7 hold their items)
reset() {
  local i it st
  cp "$FX/run.md" "$RF"
  { printf '#lane\tpath\titem\trun_id\tpid\tpid_start\tsession_id\tstate\tlast_launch_utc\tblocked_reason\n'
    for i in 1 2 3 4 5 6 7; do
      it="$(jq -r ".lanes[$((i - 1))].item" "$DOC")"; st=removed; [ "$i" -lt 6 ] || st=running
      printf 'L%s\t%s\t%s\t%s-L%s\t-\t-\t-\t%s\t-\t-\n' "$i" "$P-lanes/$RUN/L$i" "$it" "$RUN" "$i" "$st"
    done; } > "$TABLE"
  rm -rf "$P/.supervisor/run.lock" "$P/.supervisor/lane.json"
}
lf() { (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$DOC" bash "$S" lane-fill "$@" 2>&1); }

# ---- R. lane-fill --starts ------------------------------------------------------------------------------------
echo "-- R. lane-fill --starts reads the items a fill would start now"
reset
check "R1 live case 06:51Z: the full fill reads running 2 of 5 and archive-approved/02 can start (the 08:05Z reading)" \
  "$(lf "$RF" | head -2)" "lane-fill: running 2 of 5 lanes
lane-fill: slot 1 — $ITEM2 can start now and holds no lane yet (fixable: the next fill starts it with lane-create and lane-launch)"
check "R2 --starts prints exactly that item, one start line" "$(lf "$RF" --starts)" "lane-fill: start $ITEM2"
out="$(lf "$RF" --starts --write)"; rc=$?
has "R3 --starts with --write is refused (it is read-only)" "$out" "--starts is read-only, never with --write"
check "R3b … and exits non-zero" "$([ "$rc" != 0 ] && echo y)" y
grep -q 'fill:' "$RF" && bad "R4 --starts writes no ## Progress line" "$(grep 'fill:' "$RF")" || ok "R4 --starts writes no ## Progress line"
[ ! -e "$AD/$RUN.fill.json" ] && ok "R5 --starts writes no sidecar" || bad "R5 --starts writes no sidecar"
# every slot busy: L6 and L7 plus three more live rows ⇒ nothing starts
jq -c '.lanes[0].state = "running" | .lanes[1].state = "running" | .lanes[2].state = "running"' "$DOC" > "$T/full.json"
check "R6 five live lanes ⇒ --starts prints nothing" "$( (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$T/full.json" bash "$S" lane-fill "$RF" --starts 2>&1) )" ""
# a held run: nothing starts, whatever the planner would pick
jq -c '.hold = {by: "owner", since: "2026-12-19T06:50:00Z", reason: "update"}' "$DOC" > "$T/held.json"
check "R7 a run under a hold ⇒ --starts prints nothing" "$( (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$T/held.json" bash "$S" lane-fill "$RF" --starts 2>&1) )" ""

# ---- C. fleet-closeout's refill line --------------------------------------------------------------------------
echo "-- C. fleet-closeout ends with the refill this --resume owes"
reset
out="$( (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$DOC" bash "$S" fleet-closeout "$RF" 2>&1) )"
has "C1 the waiting line is still printed" "$out" "fleet-closeout: waiting — lane(s) not removed yet: L6, L7"
check "C2 the LAST line is the refill naming archive-approved/02" "$(printf '%s\n' "$out" | tail -1 | sed 's/ before it ends.*//')" \
  "fleet-closeout: refill — 1 item(s) can start now and hold no lane: $ITEM2 — this --resume starts them"
has "C3 … with the planner call at the run's own N" "$out" "plan-waves $RF --max 5"
has "C4 … and the lane-fill --write that records the fill" "$out" "then lane-fill $RF --write"
# a wave run (no wave_mode: off): its free slots wait for the wave's close, so no refill line
reset; sed -i.bak '/^- wave_mode: off/d' "$RF"; rm -f "$RF.bak"
out="$( (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$DOC" bash "$S" fleet-closeout "$RF" 2>&1) )"
hasnt "C5 a wave run prints no refill line" "$out" "refill —"
# nothing can start: no refill line, the waiting line stays the last
reset
out="$( (cd "$P" && LOOMWRIGHT_LANES_FILL_STATUS="$T/full.json" bash "$S" fleet-closeout "$RF" 2>&1) )"
hasnt "C6 no item can start ⇒ no refill line" "$out" "refill —"

# ---- G. the Stop guard blocks the woken coordinator's turn end -------------------------------------------------
echo "-- G. guard-lane-wait-armed.sh REFILL DUE"
TR="$T/coordinator.jsonl"   # the woken coordinator's transcript opens with the owner's /automate command (f854cd90)
printf '%s\n' '{"type":"user","message":{"role":"user","content":"<command-message>loomwright:automate</command-message>\n<command-name>/loomwright:automate</command-name>\n<command-args>--resume automate-2026-12-17-202218</command-args>"}}' > "$TR"
pl() { # <session_id> <cwd> <transcript> [stop_hook_active] [extra jq object]
  jq -n -c --arg s "$1" --arg c "$2" --arg t "$3" --argjson a "${4:-false}" --argjson x "${5:-{\}}" \
    '{session_id: $s, cwd: $c, transcript_path: $t, stop_hook_active: $a, hook_event_name: "Stop"} + $x'
}
guard() { LOOMWRIGHT_LANES_FILL_STATUS="${GDOC:-$DOC}" bash "$H" 2>/dev/null; }
reset
out="$(pl f854cd90 "$P" "$TR" | guard)"
check "G1 live case: a host-woken coordinator (no run lock) is blocked" "$(jq -r .decision <<<"$out" 2>/dev/null)" block
has "G1b … naming the item that can start" "$(jq -r .reason <<<"$out")" "1 item(s) of $RUN can start now in a free lane and hold no lane: $ITEM2 (running 2 of 5 lanes)"
has "G1c … and the refill steps, ending in lane-fill --write" "$(jq -r .reason <<<"$out")" "lane-fill $RF --write"
out="$(pl f854cd90 "$P/.supervisor" "$TR" | guard)"
check "G2 cwd a subdirectory of the primary ⇒ still blocked" "$(jq -r .decision <<<"$out" 2>/dev/null)" block
# the run lock's own coordinator (an interactive /automate that holds the lock), no command in its transcript
reset; mkdir -p "$P/.supervisor/run.lock"; printf 'owner\tautomate-lanes:%s\nsession_id\tsess-lock\n' "$RUN" > "$P/.supervisor/run.lock/meta"
: > "$T/empty.jsonl"
out="$(pl sess-lock "$P" "$T/empty.jsonl" | guard)"
check "G3 the lock's own coordinator session is blocked" "$(jq -r .decision <<<"$out" 2>/dev/null)" block
# the coordinator refilled: archive-approved/02 holds a lane now ⇒ nothing is due
reset
printf 'L8\t%s\t%s\t%s-L8\t-\t-\t-\trunning\t-\t-\n' "$P-lanes/$RUN/L8" "$ITEM2" "$RUN" >> "$TABLE"
jq -c --arg i "$ITEM2" '.lanes += [{lane: "L8", item: $i, state: "running", reason: "", pr: null, questions: [], held_for_load: null, hold: null}]' "$DOC" > "$T/refilled.json"
check "G4 after the refill (L8 runs archive-approved/02) the turn end is allowed" "$(pl f854cd90 "$P" "$TR" | GDOC="$T/refilled.json" guard)" "{}"

# a deferred lane (scope.sh `_lanes_sg_defer`): its row turns `abandoned` and its Queue item stays unchecked. That row
# holds no slot and no item (lane-fill's own lane-of skips removed / abandoned rows), so the item can start again.
reset
printf 'L8\t%s\t%s\t%s-L8\t-\t-\t-\tabandoned\t-\t-\n' "$P-lanes/$RUN/L8" "$ITEM2" "$RUN" >> "$TABLE"
awk -v keep="$ITEM2" -F'\t' 'FNR == NR { if ($1 ~ /^L[0-9][0-9]?$/ && $8 != "removed" && $8 != "abandoned") live[$3] = 1; next }
     /^- \[ \] / { i = substr($0, 7); if (i != keep && !(i in live)) sub(/^- \[ \] /, "- [x] ") } { print }' "$TABLE" "$RF" > "$RF.t" && mv "$RF.t" "$RF"
check "G6 the only open item without a live lane has an abandoned (deferred) row ⇒ still blocked" "$(pl f854cd90 "$P" "$TR" | guard | jq -r .decision 2>/dev/null)" block

# a Queue line with a trailing comment is read as plan-waves reads it: L7's item, commented, is still held by L7
reset
L7I="$(awk -F'\t' '$1 == "L7" { print $3 }' "$TABLE")"
awk -v l7="$L7I" '/^- \[ \] / { i = substr($0, 7); if (i != l7) sub(/^- \[ \] /, "- [x] "); else $0 = $0 "  # in L7" } { print }' "$RF" > "$RF.t" && mv "$RF.t" "$RF"
check "A15 the only open item is L7's, its Queue line commented ⇒ held, allowed" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"

# ---- A. allow cases --------------------------------------------------------------------------------------------
echo "-- A. allow"
reset
check "A1 a turn already continued by a Stop block is never blocked again" "$(pl f854cd90 "$P" "$TR" true | guard)" "{}"
check "A2 a subagent (agent_type) is never the coordinator" "$(pl f854cd90 "$P" "$TR" false '{"agent_type":"loomwright:worker"}' | guard)" "{}"
sed 's/automate-2026-12-17-202218/automate-2026-12-18-101010/' "$TR" > "$T/other.jsonl"
check "A3 a session whose /automate names another run" "$(pl s-other "$P" "$T/other.jsonl" | guard)" "{}"
check "A4 a session with no /automate command and no lock" "$(pl s-none "$P" "$T/empty.jsonl" | guard)" "{}"
sed -i.bak '/^- wave_mode: off/d' "$RF"; rm -f "$RF.bak"
check "A5 a wave run (no wave_mode: off)" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"
reset; sed -i.bak 's/^## Status: running/## Status: done/' "$RF"; rm -f "$RF.bak"
check "A6 a finished run" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"
reset; sed -i.bak 's/^## Status: running/## Status: paused/' "$RF"; rm -f "$RF.bak"
check "A7 a paused run" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"
reset; echo '{}' > "$P/.supervisor/lane.json"
check "A8 a lane checkout is never the coordinator" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"
reset
check "A9 every slot busy (five live lanes)" "$(pl f854cd90 "$P" "$TR" | GDOC="$T/full.json" guard)" "{}"
check "A10 a run under a hold" "$(pl f854cd90 "$P" "$TR" | GDOC="$T/held.json" guard)" "{}"
reset; mkdir -p "$P/.supervisor/run.lock"; printf 'owner\tautomate-lanes:%s\nsession_id\tsess-lock\n' "$RUN" > "$P/.supervisor/run.lock/meta"
check "A11 another session while the lock's holder is a different session and it typed no /automate" "$(pl s-else "$P" "$T/empty.jsonl" | guard)" "{}"
# a second `/automate --resume <this run>` while another session's lock holder is ALIVE: the live coordinator owns the
# refill, so this session is never told to lane-create (it would race it); a DEAD holder leaves the woken one in charge
reset; mkdir -p "$P/.supervisor/run.lock"; printf 'owner\tautomate-lanes:%s\nsession_id\tsess-lock\npid\t%s\n' "$RUN" "$$" > "$P/.supervisor/run.lock/meta"
check "A14 a transcript naming this run while another session's lock holder is alive ⇒ allowed" "$(pl s-second "$P" "$TR" | guard)" "{}"
sleep 0 & DEADP=$!; wait "$DEADP" 2>/dev/null
printf 'owner\tautomate-lanes:%s\nsession_id\tsess-lock\npid\t%s\n' "$RUN" "$DEADP" > "$P/.supervisor/run.lock/meta"
check "G5 the same transcript once that holder is dead ⇒ blocked (a host-woken coordinator after a dead one)" "$(pl s-second "$P" "$TR" | guard | jq -r .decision 2>/dev/null)" block
reset; awk '/^- \[ \] / { sub(/^- \[ \] /, "- [x] ") } { print }' "$RF" > "$RF.t" && mv "$RF.t" "$RF"
check "A12 no unchecked Queue item" "$(pl f854cd90 "$P" "$TR" | guard)" "{}"
check "A13 malformed payload ⇒ {}" "$(printf 'not json' | guard)" "{}"

echo
echo "test-coordinator-refill: $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
