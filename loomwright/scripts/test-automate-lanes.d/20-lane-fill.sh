declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/20-lane-fill.sh — sourced by test-automate-lanes.sh (needs only the suite's check / has /
# hasnt and $S). Every fixture lives under $T/lf; no other part's fixture is read or written.
#
# LF — lane-fill (rolling-pool item 3, run automate-2026-12-09-005520: waves of one item with no reason given).
# Each fill prints `running K of N lanes` and ONE plain-words reason per slot that runs no lane, saying whether it
# is fixable: a lane held, waiting on the owner's card, awaiting a merge, merged, parked; a free slot's next item
# sharing files with a lane (the companion rule or the declared directory that causes it), waiting on an item (or
# on the owner's card in that item's lane), with no Touches, held by the budget; only K items left. The lane
# states come from a status document through LOOMWRIGHT_LANES_FILL_STATUS (the lane-status --json shape); the
# planning half is the real `plan-waves --fill`. --write records the line once and lane-status --json shows it.
echo "-- LF. lane-fill: why a fill runs fewer lanes than N"
LFP="$T/lf/primary"; LFA="$LFP/.supervisor/automate"; mkdir -p "$LFA" "$LFP/reqs" "$LFP/.agent"
cat > "$LFP/.agent/companions.json" <<'JSON'
{"schema_version": 1, "companions": [{"when": "skills/*", "add": ["COUNTS.md"]}]}
JSON
lf_item() { { echo "# $1"; printf '\n## Depends on\n%b\n' "$2"; printf '\n## Touches\n%b\n' "$3"; } > "$LFP/reqs/$1"; }
lf_item a.md none 'skills/a.md'
lf_item b.md none 'skills/b.md'
lf_item c.md none 'x/c.sh\nshared.md'
lf_item d.md none 'd/d.sh\nshared.md'
lf_item e.md a.md 'e/e.sh'
lf_item f.md none unknown
lf_item g.md none 'g/g.sh'
lf_item h.md none 'h/h.sh'
# lf_parent <id> <N|-> <## Status> <pause_reason> <Queue item…> — a coordinator run file (`-` = no parallel line)
lf_parent() {
  local id="$1" n="$2" st="$3" pa="$4" q=""; shift 4
  for x in "$@"; do q="$q- [ ] reqs/$x
"; done
  { printf '# Automate Run: %s\n\n## Status: %s\n\n## Run Config\n- mode: safe | limit: 9\n' "$id" "$st"
    [ "$n" = - ] || printf -- '- parallel: %s\n' "$n"
    printf '\n## Queue\n%s\n## Current\n- item: null | status: null\n- pause_reason: %s\n\n## Progress\n- 2026-12-17T00:00:00Z run created\n' "$q" "$pa"; } > "$LFA/$id.md"
}
# lf_doc <file> <run_status> <park_reason|null> <lane JSON objects…> — a lane-status --json document
lf_doc() {
  local f="$1" rs="$2" pr="$3"; shift 3
  printf '{"schema_version":1,"lanes":[%s],"run_status":"%s","active":true,"park_reason":%s,"hold":null}\n' \
    "$(IFS=,; printf '%s' "$*")" "$rs" "$pr" > "$f"
}
lf_lane() { # <lane> <item> <state> [questions JSON] [extra JSON fields]
  printf '{"lane":"%s","item":"reqs/%s","state":"%s","reason":"","pr":"https://github.com/o/r/pull/%s","questions":%s,"held_for_load":null,"hold":null%s}' \
    "$1" "$2" "$3" "${1#L}" "${4:-[]}" "${5:+,$5}"
}
# the suite exports a helpers stub (LOOMWRIGHT_LANES_HELPERS): lane-fill needs the real planner
LF_H="${SC:-$HERE}/automate-helpers.sh"
lf() { local doc="$1"; shift; LOOMWRIGHT_LANES_HELPERS="$LF_H" LOOMWRIGHT_LANES_FILL_STATUS="$doc" bash "$S" lane-fill "$@" 2>&1; }

# LF1 no lane, two disjoint items, N = 3 ⇒ both can start (no lane yet), and the third slot has no item left
LF1=automate-2026-12-17-010001; lf_parent "$LF1" 3 running null g.md h.md; lf_doc "$T/lf/d1" running null
check "LF1 nothing running, 2 items, N 3 ⇒ running 0 of 3, two not_started slots, then only 2 items left" \
  "$(lf "$T/lf/d1" "$LFA/$LF1.md")" "lane-fill: running 0 of 3 lanes
lane-fill: slot 1 — reqs/g.md can start now and holds no lane yet (fixable: the next fill starts it with lane-create and lane-launch)
lane-fill: slot 2 — reqs/h.md can start now and holds no lane yet (fixable: the next fill starts it with lane-create and lane-launch)
lane-fill: slot 3 — only 2 item(s) left in the Queue (clears when: nothing to fix: every unchecked item already runs or waits)"

# LF2 L1 runs a.md: b.md shares the file the companion rule adds (fixable: narrow the rule); d.md shares a DECLARED
#     file with c.md in L2 (clears when L2 merges)
LF2=automate-2026-12-17-010002; lf_parent "$LF2" 4 running null a.md c.md b.md d.md
lf_doc "$T/lf/d2" running null "$(lf_lane L1 a.md running)" "$(lf_lane L2 c.md running)"
out="$(lf "$T/lf/d2" "$LFA/$LF2.md")"
has "LF2 running 2 of 4" "$out" "lane-fill: running 2 of 4 lanes"
has "LF2b companion-added file ⇒ same files as L1, the rule named, fixable" "$out" \
  "lane-fill: slot 1 — reqs/b.md: same files as L1 (reqs/a.md): COUNTS.md, added by the companion rule skills/* in .agent/companions.json (fixable: narrow that rule in .agent/companions.json"
has "LF2c a file both declare ⇒ same files as L2, clears when L2 merges" "$out" \
  "lane-fill: slot 2 — reqs/d.md: same files as L2 (reqs/c.md): shared.md (both items declare it) (clears when: it frees once L2 merges)"

# LF3 every occupied-but-idle lane state: a question (its id is the card), held for load, awaiting merge, merged,
#     escalated — none counts as running
LF3=automate-2026-12-17-010003; lf_parent "$LF3" 5 running null a.md c.md g.md h.md e.md
lf_doc "$T/lf/d3" running null \
  "$(lf_lane L1 a.md awaiting_input '[{"id":"toolu_q1","items":[{"header":"AUT-OVERLAP"}]}]')" \
  "$(lf_lane L2 c.md held_for_load '[]' '"held_for_load":"load 12/8 CPUs"')" \
  "$(lf_lane L3 g.md awaiting_merge)" "$(lf_lane L4 h.md merged)" "$(lf_lane L5 e.md escalated)"
out="$(lf "$T/lf/d3" "$LFA/$LF3.md")"
check "LF3 five lanes, none running ⇒ running 0 of 5, one line per lane" "$(printf '%s\n' "$out" | sed -E 's/ \((fixable|clears when): .*//')" "lane-fill: running 0 of 5 lanes
lane-fill: slot 1 — L1 (reqs/a.md) waits on the owner's card toolu_q1 (AUT-OVERLAP)
lane-fill: slot 2 — L2 (reqs/c.md) is held: load 12/8 CPUs
lane-fill: slot 3 — L3 (reqs/g.md) waits on the owner to merge https://github.com/o/r/pull/3
lane-fill: slot 4 — L4 (reqs/h.md) is merged; its slot frees at the next fleet-closeout
lane-fill: slot 5 — L5 (reqs/e.md) is escalated"
has "LF3b the load hold is not fixable (it clears itself)" "$out" "is held: load 12/8 CPUs (clears when: it starts itself once the load drops"

# LF4 a dependency: e.md waits on a.md; a.md's lane L1 waits on the owner ⇒ owner_card naming the card; running ⇒ waiting_on_item
LF4=automate-2026-12-17-010004; lf_parent "$LF4" 2 running null a.md e.md
lf_doc "$T/lf/d4a" running null "$(lf_lane L1 a.md awaiting_input '[{"id":"toolu_q9","items":[{"header":"LP-SCOPE"}]}]')"
has "LF4 the dependency's lane waits on the owner ⇒ the card is named" "$(lf "$T/lf/d4a" "$LFA/$LF4.md")" \
  "lane-fill: slot 2 — reqs/e.md: waiting on reqs/a.md, whose lane L1 waits on the owner's card toolu_q9 (fixable: answer toolu_q9"
lf_doc "$T/lf/d4b" running null "$(lf_lane L1 a.md running)"
has "LF4b the dependency's lane runs ⇒ waiting on it, clears when it merges" "$(lf "$T/lf/d4b" "$LFA/$LF4.md")" \
  "lane-fill: slot 1 — reqs/e.md: waiting on reqs/a.md (L1) (clears when: it starts once reqs/a.md merges)"

# LF5 an item with no usable Touches beside a running lane ⇒ no_touches, fixable
LF5=automate-2026-12-17-010005; lf_parent "$LF5" 2 running null g.md f.md
lf_doc "$T/lf/d5" running null "$(lf_lane L1 g.md running)"
has "LF5 no Touches ⇒ it runs alone, fixable by adding Touches" "$(lf "$T/lf/d5" "$LFA/$LF5.md")" \
  "lane-fill: slot 1 — reqs/f.md has no usable ## Touches (declared unknown), so it runs alone (fixable: add a ## Touches section"

# LF6 a startable item with no lane after a budget line that held items back ⇒ hold (the budget), not fixable
LF6=automate-2026-12-17-010006; lf_parent "$LF6" 2 running null g.md h.md
printf -- '- 2026-12-17T00:01:00Z budget: session — reqs/h.md and 0 more queued; resumes 09:00\n' >> "$LFA/$LF6.md"
lf_doc "$T/lf/d6" running null "$(lf_lane L1 g.md running)"
has "LF6 the budget held it ⇒ hold, naming the budget line" "$(lf "$T/lf/d6" "$LFA/$LF6.md")" \
  "lane-fill: slot 1 — reqs/h.md can start but the usage budget held it back (budget: session — reqs/h.md and 0 more queued; resumes 09:00) (clears when:"

# LF7 a paused run ⇒ every free slot: nothing starts (one hold reason each)
LF7=automate-2026-12-17-010007; lf_parent "$LF7" 2 paused budget_deferred g.md h.md
lf_doc "$T/lf/d7" paused '"budget_deferred"'
check "LF7 a paused run ⇒ running 0 of 2, both slots hold" "$(lf "$T/lf/d7" "$LFA/$LF7.md" | sed 's/ (clears when: .*//')" "lane-fill: running 0 of 2 lanes
lane-fill: slot 1 — nothing starts: the run is paused (budget_deferred)
lane-fill: slot 2 — nothing starts: the run is paused (budget_deferred)"

# LF8 --write: ONE Progress line and the sidecar; the same fill again writes nothing; lane-status --json shows `fill`
out="$(lf "$T/lf/d2" "$LFA/$LF2.md" --write)"
has "LF8 --write ⇒ written" "$out" "lane-fill: written"
check "LF8b ONE ## Progress fill line, the slots joined" "$(grep -c '^- [0-9T:Z-]* fill: running 2 of 4 lanes — slot 1: reqs/b.md: same files as L1' "$LFA/$LF2.md" | tr -d ' ')" 1
check "LF8c the sidecar: running, max, two same_files slots, fixable then not, fills 1" \
  "$(jq -c '[.schema_version, .running, .max, [.slots[] | [.kind, .fixable, .lane]], .fills, .counts]' "$LFA/$LF2.fill.json")" \
  '[1,2,4,[["same_files",true,"L1"],["same_files",false,"L2"]],1,{"same_files":2}]'
check "LF8d the same fill again ⇒ unchanged, still ONE line" \
  "$(lf "$T/lf/d2" "$LFA/$LF2.md" --write | tail -1):$(grep -c ' fill: running ' "$LFA/$LF2.md" | tr -d ' ')" "lane-fill: unchanged:1"
check "LF8e lane-status --json carries the record as fill, after hold" \
  "$(LOOMWRIGHT_LANES_HELPERS="$LF_H" bash "$S" lane-status "$LFA/$LF2.md" --json 2>/dev/null | jq -c '[(keys_unsorted | .[-3:]), .fill.line == ($l | .[0])]' --slurpfile l <(jq '.line' "$LFA/$LF2.fill.json"))" \
  '[["hold","fill","parallel"],true]'
check "LF8f no record ⇒ fill null" "$(LOOMWRIGHT_LANES_HELPERS="$LF_H" bash "$S" lane-status "$LFA/$LF1.md" --json 2>/dev/null | jq -c '.fill')" null
lf "$T/lf/d4b" "$LFA/$LF2.md" --write >/dev/null
# (only L1 runs now: c.md can start, b.md shares L1's companion file, d.md shares c.md's declared one)
check "LF8g a different fill ⇒ a second line, fills 2, counts summed" \
  "$(grep -c ' fill: running ' "$LFA/$LF2.md" | tr -d ' '):$(jq -c '[.fills, .counts]' "$LFA/$LF2.fill.json")" '2:[2,{"same_files":4,"not_started":1}]'

# LF9 the run-end line (the parent finalize appends it): fills, reasons by kind, the last line
check "LF9 _lanes_fill_summary names the fills, the reasons by kind and the last line" \
  "$( ( . "$S"; _lanes_fill_summary "$LFA/$LF2.md" ) 2>/dev/null | sed 's/; last: .*//')" \
  "fill summary: 2 fill(s) recorded; slots not running a lane, by reason: same_files 4, not_started 1"
check "LF9b no record ⇒ no line" "$( ( . "$S"; _lanes_fill_summary "$LFA/$LF1.md" ) 2>/dev/null)" ""

# LF10 refusals: no --max and no parallel line; not a parent run file
LF10=automate-2026-12-17-010010; lf_parent "$LF10" - running null g.md
check "LF10 no --max and no '- parallel: N' ⇒ refused, exit 1" "$(lf "$T/lf/d1" "$LFA/$LF10.md"; echo "rc=$?")" \
  "lane-fill: refused — no --max and no '- parallel: N' in ## Run Config
rc=1"
has "LF10b --max given ⇒ it reads that instead" "$(lf "$T/lf/d1" "$LFA/$LF10.md" --max 1)" "lane-fill: running 0 of 1 lanes"
# LF10d-f an explicit but invalid --max names --max, never the Run Config line; a zero parallel line names that line
for v in 0 abc -1 01; do
  check "LF10d --max '$v' ⇒ refused naming --max, exit 1" "$(lf "$T/lf/d1" "$LFA/$LF10.md" --max "$v"; echo "rc=$?")" \
    "lane-fill: refused — --max must be a whole number of 1 or more, got '$v'
rc=1"
done
LF10Z=automate-2026-12-17-010011; lf_parent "$LF10Z" 0 running null g.md
check "LF10e '- parallel: 0' and no --max ⇒ refused naming the Run Config value, exit 1" "$(lf "$T/lf/d1" "$LFA/$LF10Z.md"; echo "rc=$?")" \
  "lane-fill: refused — ## Run Config says '- parallel: 0', not a lane count of 1 or more
rc=1"
has "LF10f an explicit valid --max wins over '- parallel: 0'" "$(lf "$T/lf/d1" "$LFA/$LF10Z.md" --max 2)" "lane-fill: running 0 of 2 lanes"
has "LF10c a run file outside .supervisor/automate/ ⇒ refused" "$(lf "$T/lf/d1" "$LFP/reqs/g.md"; echo "rc=$?")" "rc=1"

# LF11 a planner that answers nothing (exit 0, empty stdout) is unknown — never read as "only K items left" — and
#      --write records nothing
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/lf/empty-helpers.sh"
out="$(LOOMWRIGHT_LANES_HELPERS="$T/lf/empty-helpers.sh" LOOMWRIGHT_LANES_FILL_STATUS="$T/lf/d1" bash "$S" lane-fill "$LFA/$LF1.md" --write 2>&1)"
check "LF11 an empty planner answer ⇒ unknown, nothing recorded" \
  "$(printf '%s\n' "$out" | tail -1):$(grep -c ' fill: running ' "$LFA/$LF1.md" | tr -d ' '):$([ -e "$LFA/$LF1.fill.json" ] && echo sidecar || echo none)" \
  "lane-fill: unknown — plan-waves --fill printed no 'fill <K> <N>' line:0:none"

# ---- LJ: lane-fill --json, the read-only fill-plan report (cockpit report `fill-plan`) ----------------------------
# One object computed now, never read from <run_id>.fill.json: running/max, the free-slot rows exactly as --write
# would record them, and ONE row per unchecked Queue item with its current reason (docs/result-schemas/
# lane-fill-json.md). The realistic fixture is shaped on run automate-2026-12-17-202218 (2026-12-21: 1 of 5 lanes
# running per its fill record while 12 of 17 queued items had no reason): L11 runs an item that declares
# docs/ARCHITECTURE_CONTRACTS.md, L12 is held for load, several items declare that same file, several wait on an item
# that has not merged. Compared with fixtures/lane-fill-json/live-shape.golden after lj_norm (the `at` stamp);
# WRITE_GOLDENS=1 rewrites it (a local seam CI never sets). Fixtures live under $T/lj.
echo "-- LJ. lane-fill --json: the fill-plan report"
LJP="$T/lj/primary"; LJA="$LJP/.supervisor/automate"; LJG="$HERE/fixtures/lane-fill-json"; mkdir -p "$LJA" "$LJP/reqs"
lj_item() { { echo "# $1"; printf '\n## Depends on\n%b\n' "$2"; printf '\n## Touches\n%b\n' "$3"; } > "$LJP/reqs/$1"; }
lj_item claim.md none 'docs/ARCHITECTURE_CONTRACTS.md\nscripts/claim.sh'
lj_item budget.md claim.md 'scripts/budget.sh'
lj_item drain.md none 'docs/ARCHITECTURE_CONTRACTS.md\nscripts/drain.sh'
lj_item verdict.md none 'docs/ARCHITECTURE_CONTRACTS.md\nscripts/verdict.sh'
lj_item gate-auto.md verdict.md 'scripts/gate-auto.sh'
lj_item guard.md none 'docs/ARCHITECTURE_CONTRACTS.md\nscripts/guard.sh'
lj_item cfg-a.md none 'scripts/cfg-a.sh'
lj_item cfg-b.md cfg-a.md 'scripts/cfg-b.sh'
lj_item cfg-c.md cfg-a.md 'scripts/cfg-c.sh'
lj_item headless.md none unknown
lj_item replay.md verdict.md 'scripts/replay.sh'
lj_item routing.md none 'scripts/routing.sh'
lj_item provider.md none 'scripts/provider.sh'
lj_item docs.md none 'scripts/docs.sh'
lj_item ui.md none 'scripts/ui.sh'
LJ1=automate-2026-12-21-090001
lj_parent() { # <id> <## Status> <pause_reason> <item…> — a coordinator run file, `- parallel: 5`, one row checked off
  local id="$1" st="$2" pa="$3" q="- [x] reqs/done.md
"; shift 3
  for x in "$@"; do q="$q- [ ] reqs/$x
"; done
  printf '# Automate Run: %s\n\n## Status: %s\n\n## Run Config\n- mode: safe | limit: 20\n- parallel: 5\n\n## Queue\n%s\n## Current\n- item: null | status: null\n- pause_reason: %s\n\n## Progress\n- 2026-12-21T09:00:00Z run created\n' \
    "$id" "$st" "$q" "$pa" > "$LJA/$id.md"
}
LJ_Q="claim.md budget.md drain.md verdict.md gate-auto.md guard.md cfg-a.md cfg-b.md cfg-c.md headless.md replay.md routing.md docs.md ui.md provider.md"
# shellcheck disable=SC2086
lj_parent "$LJ1" running null $LJ_Q
lf_doc "$T/lj/d1" running null "$(lf_lane L11 claim.md running)" \
  "$(lf_lane L12 provider.md held_for_load '[]' '"held_for_load":"load overloaded"')"
lj_norm() { sed -e 's/"at":"[^"]*"/"at":"<TS>"/'; }
lj() { local doc="$1"; shift; LOOMWRIGHT_LANES_HELPERS="$LF_H" LOOMWRIGHT_LANES_FILL_STATUS="$doc" bash "$S" lane-fill "$@" 2>&1; }
LJ_OUT="$(lj "$T/lj/d1" "$LJA/$LJ1.md" --json)"; LJ_RC=$?
check "LJ1 --json exits 0 with ONE JSON object, status ok, schema_version 1" \
  "$LJ_RC:$(jq -s -c '[length, .[0].schema_version, .[0].status, .[0].running, .[0].max, .[0].occupied, .[0].free]' <<<"$LJ_OUT" 2>&1)" '0:[1,1,"ok",1,5,2,3]'
LJ_G="$(printf '%s\n' "$LJ_OUT" | lj_norm)"
if [ "${WRITE_GOLDENS:-0}" = 1 ]; then mkdir -p "$LJG"; printf '%s\n' "$LJ_G" | jq . > "$LJG/live-shape.golden"; fi
check "LJ1b the realistic fixture equals fixtures/lane-fill-json/live-shape.golden" \
  "$(printf '%s\n' "$LJ_G" | jq .)" "$(cat "$LJG/live-shape.golden" 2>/dev/null)"
check "LJ2 every unchecked Queue item has ONE row, in Queue order (the checked-off row has none)" \
  "$(jq -r '[.queued, (.items | map(.item | sub("^reqs/"; "")) | join(" "))] | join(":")' <<<"$LJ_OUT")" "15:$LJ_Q"
check "LJ2b the counts a client words its summary from (running · same files as L11 · waiting on an unmerged item · …)" \
  "$(jq -c '.counts' <<<"$LJ_OUT")" '{"running":1,"waiting_on_item":5,"same_files":3,"not_started":3,"no_touches":1,"no_free_slot":1,"hold":1}'
check "LJ2c each item that declares L11's file names its own lane (null) and the running lane it waits on (companion_lane)" \
  "$(jq -c '[.items[] | select(.kind == "same_files") | [.item, .lane, .companion_lane]]' <<<"$LJ_OUT")" \
  '[["reqs/drain.md",null,"L11"],["reqs/verdict.md",null,"L11"],["reqs/guard.md",null,"L11"]]'
check "LJ2d past the last free slot a conflict-free item reads no_free_slot, never not_started" \
  "$(jq -c '[.items[] | select(.item == "reqs/ui.md") | .kind], [.slots[] | .kind]' <<<"$LJ_OUT" | paste -sd ' ' -)" \
  '["no_free_slot"] ["hold","not_started","not_started","not_started"]'
# LJ3 slots[] are the rows --write records: the same fill written on a copy of the run file gives the same slots
LJ3=automate-2026-12-21-090003; sed "s/$LJ1/$LJ3/" "$LJA/$LJ1.md" > "$LJA/$LJ3.md"
lj "$T/lj/d1" "$LJA/$LJ3.md" --write >/dev/null
check "LJ3 slots[] equal the sidecar's slots for the same fill (and line too)" \
  "$(jq -c '[.slots, .line]' <<<"$LJ_OUT")" "$(jq -c '[.slots, .line]' "$LJA/$LJ3.fill.json" 2>&1)"
# LJ4 strictly read-only: no file under the primary changes (run file, sidecar, Progress, lane state), through the
#     real lane-status too; the control shows the same snapshot sees a --write
lj_snap() { ( cd "$LJP" && find . -type f | env LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done ); }
cp "$LJA/$LJ3.fill.json" "$LJA/$LJ1.fill.json"   # a stale record next to the run: --json must neither read nor touch it
b="$(lj_snap)"
lj "$T/lj/d1" "$LJA/$LJ1.md" --json >/dev/null
LOOMWRIGHT_LANES_HELPERS="$LF_H" bash "$S" lane-fill "$LJA/$LJ1.md" --json >/dev/null 2>&1
check "LJ4 --json (status seam and real lane-status) changes no file under the primary" "$(lj_snap)" "$b"
lj "$T/lj/d4x" "$LJA/$LJ1.md" --write >/dev/null 2>&1
if [ "$(lj_snap)" != "$b" ]; then check "LJ4b control: the same snapshot sees a --write" seen seen; else check "LJ4b control: the same snapshot sees a --write" unseen seen; fi
jq '.running = 4 | .slots = []' "$LJA/$LJ3.fill.json" > "$LJA/$LJ1.fill.json"
check "LJ4c the report is computed now, not read from <run_id>.fill.json (a doctored record changes nothing)" \
  "$(lj "$T/lj/d1" "$LJA/$LJ1.md" --json | jq -c '[.running, (.slots | length)]')" "$(jq -c '[.running, (.slots | length)]' <<<"$LJ_OUT")"
# LJ5 fail-SAFE: every refusal and unreadable source is status unknown with a reason, exit 0
lj_unk() { local o rc; o="$(lj "$@")"; rc=$?; printf '%s:%s' "$rc" "$(jq -c '[.status, .running, .max, (.items | length), (.reason | split(" — ")[0] | split(":")[0])]' <<<"$o" 2>&1)"; }
check "LJ5 not a run file ⇒ unknown, exit 0" "$(lj_unk "$T/lj/d1" "$LJP/reqs/claim.md" --json)" '0:["unknown",null,null,0,"refused"]'
check "LJ5b the literal placeholder a host forgot to fill ⇒ unknown, exit 0" "$(lj_unk "$T/lj/d1" '<runfile>' --json)" '0:["unknown",null,null,0,"refused"]'
LJ5=automate-2026-12-21-090005; sed '/^- parallel:/d' "$LJA/$LJ1.md" > "$LJA/$LJ5.md"
check "LJ5c no '- parallel: N' and no --max ⇒ unknown, exit 0" "$(lj_unk "$T/lj/d1" "$LJA/$LJ5.md" --json)" '0:["unknown",null,null,0,"refused"]'
check "LJ5d an invalid --max ⇒ unknown, exit 0" "$(lj_unk "$T/lj/d1" "$LJA/$LJ1.md" --max 0 --json)" '0:["unknown",null,null,0,"refused"]'
printf 'not json\n' > "$T/lj/dbad"
check "LJ5e an unreadable lane-status document ⇒ unknown (never \"0 running\"), max kept" \
  "$(lj_unk "$T/lj/dbad" "$LJA/$LJ1.md" --json)" '0:["unknown",null,5,0,"lane-status --json was unreadable"]'
o="$(LOOMWRIGHT_LANES_HELPERS="$T/lf/empty-helpers.sh" LOOMWRIGHT_LANES_FILL_STATUS="$T/lj/d1" bash "$S" lane-fill "$LJA/$LJ1.md" --json 2>&1)"
check "LJ5f a planner that answers nothing ⇒ unknown, running and max kept" \
  "$(jq -c '[.status, .running, .max, .reason]' <<<"$o")" "[\"unknown\",1,5,\"plan-waves --fill printed no 'fill <K> <N>' line\"]"
# LJ6 a paused run: what would start reads hold, an item with its own reason keeps it
LJ6=automate-2026-12-21-090006; lj_parent "$LJ6" paused budget_deferred cfg-a.md cfg-b.md routing.md
lf_doc "$T/lj/d6" paused '"budget_deferred"'
check "LJ6 paused ⇒ startable items hold, a dependency keeps waiting_on_item" \
  "$(lj "$T/lj/d6" "$LJA/$LJ6.md" --json | jq -c '[.items[] | [.kind, (.text | split(":")[0])]]')" \
  '[["hold","nothing starts"],["waiting_on_item","reqs/cfg-b.md"],["hold","nothing starts"]]'
# LJ7 --json is a report on its own
check "LJ7 --json with --write is a usage error, nothing written" \
  "$(lj "$T/lj/d1" "$LJA/$LJ6.md" --json --write >/dev/null 2>&1; echo "rc=$?"):$([ -e "$LJA/$LJ6.fill.json" ] && echo sidecar || echo none)" "rc=1:none"
# LJ8 the planner's --each reading: past --max every item is checked alone against the held set (no `full`, a start
#     adds nothing to it), so a later item is never said to share files with one that only starts in that reading
LJ8L="$T/lj/each.list"; printf '%s\n' "$LJP/reqs/drain.md" "$LJP/reqs/verdict.md" "$LJP/reqs/routing.md" > "$LJ8L"
check "LJ8 plan-waves --fill --each: past --max 1, drain and routing start alone, verdict shares nothing with drain" \
  "$(bash "$LF_H" plan-waves "$LJ8L" --max 1 --fill --each --root "$LJP" 2>/dev/null | sed "s|$LJP/||g")" "fill 0 1
start reqs/drain.md
start reqs/verdict.md
start reqs/routing.md"
check "LJ8b without --each the same list reads full past --max 1" \
  "$(bash "$LF_H" plan-waves "$LJ8L" --max 1 --fill --root "$LJP" 2>/dev/null | sed "s|$LJP/||g" | cut -f1,2)" "fill 0 1
start reqs/drain.md
wait reqs/verdict.md	full
wait reqs/routing.md	full"
check "LJ8c --each outside --fill is a usage error" \
  "$(bash "$LF_H" plan-waves "$LJ8L" --max 1 --each --root "$LJP" >/dev/null 2>&1; echo "rc=$?")" "rc=1"
has "LJ8d … and the usage block it prints lists --each under --fill (the runtime usage never drifts from the help banner)" \
  "$(bash "$LF_H" plan-waves "$LJ8L" --max 1 --each --root "$LJP" 2>&1 >/dev/null)" "--fill [--running <i1,i2,…>] [--deferred <i1,i2,…>] [--each]]"
# LJ9 the per-row fallbacks are rows, never a whole-report failure: a lane whose item the planner names in another
#     form (no lane row matches), a `full` item the --each reading gives no answer, a planner kind this reader does
#     not know — each an `unknown` row with its own text; the rest of the report stays `ok`
LJ9=automate-2026-12-21-090009; lj_parent "$LJ9" running null cfg-a.md routing.md docs.md
lf_doc "$T/lj/d9" running null '{"lane":"L1","item":"./reqs/cfg-a.md","state":"running","reason":"","pr":null,"questions":[],"held_for_load":null,"hold":null}'
check "LJ9 an item held under another path form ⇒ an unknown row naming it, report ok" \
  "$(lj "$T/lj/d9" "$LJA/$LJ9.md" --json | jq -c '[.status, [.items[] | select(.item == "reqs/cfg-a.md") | .kind, (.text | test("no lane row names it"))]]')" \
  '["ok",["unknown",true]]'
cat > "$T/lj/stub-helpers.sh" <<'STUB'
#!/usr/bin/env bash
# a planner stub: the first reading reads routing `full` and docs an unknown kind; the --each reading answers nothing for routing
case " $* " in
  *" --each "*) printf 'fill 0 5\n' ;;
  *) printf 'fill 0 5\nstart reqs/cfg-a.md\nwait reqs/routing.md\tfull\t5\nwait reqs/docs.md\tweird\tx\n' ;;
esac
STUB
lf_doc "$T/lj/d9b" running null
check "LJ9b a full item the --each reading omits, and a planner kind this reader does not know ⇒ unknown rows, report ok" \
  "$(LOOMWRIGHT_LANES_HELPERS="$T/lj/stub-helpers.sh" LOOMWRIGHT_LANES_FILL_STATUS="$T/lj/d9b" bash "$S" lane-fill "$LJA/$LJ9.md" --json 2>&1 \
     | jq -c '[.status, [.items[] | [.kind, (.text | sub("^reqs/[a-z-]+\\.md: "; ""))]]]')" \
  '["ok",[["not_started","reqs/cfg-a.md can start now and holds no lane yet"],["unknown","the second planner reading gave it no row"],["unknown","the planner gave a reason this reader does not know (weird)"]]]'

# LD — a scope re-gate's "Defer to next wave" holds until the overlap clears (run automate-2026-12-17-202218,
#     2026-12-22): L19 deferred review-loop-honours-the-repos-routing for sharing a file with L15 (PR #1284 open), and
#     the fill three minutes later relaunched it as L20 into the same overlap — the planner compares DECLARED Touches,
#     and the shared file was only in the widened plans. g.md and h.md declare disjoint files; h.md's lane L2 shared
#     g/extra.sh with L1 and was deferred. While L1 holds its slot (running, or parked on its PR) h.md is `deferred`,
#     never `can start now`, and --starts names nothing; once L1 is gone, h.md can start.
LD1=automate-2026-12-22-185117; lf_parent "$LD1" 5 running null g.md h.md
printf -- '- 2026-12-22T18:51:17Z scope re-gate: L2 defer to next wave — reqs/h.md left unchecked for the next plan-waves (shared g/extra.sh with L1, L2)\n' >> "$LFA/$LD1.md"
lf_doc "$T/lf/ld1" running null "$(lf_lane L1 g.md running)"
out="$(lf "$T/lf/ld1" "$LFA/$LD1.md")"
has "LD1 the deferred item, while L1 runs ⇒ a deferred slot naming the defer and L1, not fixable" "$out" \
  "lane-fill: slot 1 — reqs/h.md: deferred to the next wave by L2's scope re-gate at 2026-12-22T18:51:17Z for sharing g/extra.sh with L1 (running), which still holds its slot (clears when: it starts once L1 merges and fleet-closeout removes it, or its lane is abandoned)"
hasnt "LD1b … never 'can start now'" "$out" "reqs/h.md can start now"
check "LD1c --starts names nothing (fleet-closeout's refill line and the Stop guard read it)" "$(lf "$T/lf/ld1" "$LFA/$LD1.md" --starts)" ""
check "LD1d --json: its items[] row is deferred, naming L1" \
  "$(lf "$T/lf/ld1" "$LFA/$LD1.md" --json | jq -c '[.status, [.items[] | select(.item == "reqs/h.md") | .kind, .companion_lane]]')" '["ok",["deferred","L1"]]'
lf_doc "$T/lf/ld2" running null "$(lf_lane L1 g.md awaiting_merge)"
has "LD2 L1 parked on its PR still holds the overlap ⇒ still deferred" "$(lf "$T/lf/ld2" "$LFA/$LD1.md")" \
  "reqs/h.md: deferred to the next wave by L2's scope re-gate at 2026-12-22T18:51:17Z for sharing g/extra.sh with L1 (awaiting_merge)"
lf_doc "$T/lf/ld3" running null
check "LD3 L1 gone (removed; g.md is back in the Queue here) ⇒ h.md can start" "$(lf "$T/lf/ld3" "$LFA/$LD1.md" --starts)" "lane-fill: start reqs/g.md
lane-fill: start reqs/h.md"
# LD4 the planner itself: --deferred makes the item wait `deferred`, and it holds nothing, so an item that shares a
#     DECLARED file with it still starts (it never reads as "same files as h.md, which starts in this fill")
lf_item i.md none 'h/h.sh'
LD4=automate-2026-12-22-185118; lf_parent "$LD4" 5 running null h.md i.md
check "LD4 plan-waves --fill --deferred ⇒ the deferred item waits, the item that shares its declared file starts" \
  "$(bash "$LF_H" plan-waves "$LFA/$LD4.md" --max 5 --fill --deferred reqs/h.md --root "$LFP" 2>/dev/null | sed "s|$LFP/||g")" "fill 0 5
wait reqs/h.md	deferred
start reqs/i.md"
check "LD4b --deferred outside --fill is a usage error" \
  "$(bash "$LF_H" plan-waves "$LFA/$LD4.md" --max 5 --deferred reqs/h.md --root "$LFP" >/dev/null 2>&1; echo "rc=$?")" "rc=1"
# LD5 a defer that shared files with TWO other live lanes (L3 runs j.md, L4 is parked on l.md's PR; L5 is k.md's own
#     lane) ⇒ the slot text and its fix name both, `hold their slots`; --json companion_lane stays the first (the
#     field is singular). With L3 gone k.md is still deferred on L4 alone, in the single-lane words.
lf_item j.md none 'j/j.sh'
lf_item k.md none 'k/k.sh'
lf_item l.md none 'l/l.sh'
LD5=automate-2026-12-22-185119; lf_parent "$LD5" 5 running null j.md k.md l.md
printf -- '- 2026-12-22T18:51:19Z scope re-gate: L5 defer to next wave — reqs/k.md left unchecked for the next plan-waves (shared k/extra.sh with L3, L4, L5)\n' >> "$LFA/$LD5.md"
lf_doc "$T/lf/ld5" running null "$(lf_lane L3 j.md running)" "$(lf_lane L4 l.md awaiting_merge)"
out="$(lf "$T/lf/ld5" "$LFA/$LD5.md")"
has "LD5 two overlapping live lanes ⇒ the slot names both and says they hold their slots, the fix names both" "$out" \
  "reqs/k.md: deferred to the next wave by L5's scope re-gate at 2026-12-22T18:51:19Z for sharing k/extra.sh with L3 (running), L4 (awaiting_merge), which still hold their slots (clears when: it starts once each of L3, L4 merges and fleet-closeout removes it, or is abandoned)"
hasnt "LD5b … never 'can start now'" "$out" "reqs/k.md can start now"
check "LD5c --json: companion_lane is the first lane, the text and fix name both" \
  "$(lf "$T/lf/ld5" "$LFA/$LD5.md" --json | jq -c '[.items[] | select(.item == "reqs/k.md") | .kind, .companion_lane, (.text | test("L3 \\(running\\), L4 \\(awaiting_merge\\), which still hold their slots$")), .fix]')" \
  '["deferred","L3",true,"it starts once each of L3, L4 merges and fleet-closeout removes it, or is abandoned"]'
lf_doc "$T/lf/ld5d" running null "$(lf_lane L4 l.md awaiting_merge)"
has "LD5d L3 gone, L4 still parked ⇒ still deferred, naming L4 alone in the single-lane words" "$(lf "$T/lf/ld5d" "$LFA/$LD5.md")" \
  "reqs/k.md: deferred to the next wave by L5's scope re-gate at 2026-12-22T18:51:19Z for sharing k/extra.sh with L4 (awaiting_merge), which still holds its slot (clears when: it starts once L4 merges and fleet-closeout removes it, or its lane is abandoned)"

# LW — every waiting item is named on the recorded fill line, not only one per free slot (run automate-2026-12-17-202218,
#     fill 2026-12-23T02:12:02Z). L22/L23/L24 were held for load; the two free slots named 08a (same files as L22) and
#     08b (waits on 08a), and the line stopped there, so the routing item looked runnable but slot-less. It shared
#     dispatch-pr-review.sh with L22, and 08c waited on 08b. The recorded line (Progress, sidecar, --json .line) now ends
#     `N more wait: <short item> — <reason>; …` from the --json items[] rows, capped with the rest counted; the
#     plain slot lines Studio's refill watcher parses are unchanged.
lw_item() { { echo "# $1"; printf '\n## Depends on\n%b\n' "$2"; printf '\n## Touches\n%b\n' "$3"; } > "$LFP/reqs/lw-$1"; }
lw_item 01-drain.md none 'scripts/dispatch-pr-review.sh\nscripts/test-dispatch-pr-review.sh\nskills/review-heal/SKILL.md\ndocs/HOOKS.md\ndocs/ARCHITECTURE_CONTRACTS.md'
lw_item 09-headless.md none 'scripts/headless.sh'
lw_item 13-replay.md none 'scripts/replay-eval.sh'
lw_item 08a-config-core.md none 'scripts/config-integrity.sh\ndocs/HOOKS.md'
lw_item 08b-config-plugins.md lw-08a-config-core.md 'scripts/config-integrity.sh'
lw_item 08c-config-instructions.md lw-08b-config-plugins.md 'scripts/config-integrity.sh'
lw_item routing.md none 'scripts/dispatch-pr-review.sh\nscripts/resolve-routing.sh'
lw_item ci-tests.md lw-routing.md 'scripts/dispatch-pr-review.sh'
lw_item routed-edit.md none 'docs/ARCHITECTURE_CONTRACTS.md\nscripts/write-run.sh'
lw_item routing-e2e.md lw-routed-edit.md 'scripts/routing-e2e.sh'
lw_item spare-1.md lw-08c-config-instructions.md 'x/s1.sh'
LW1=automate-2026-12-23-021202
lf_parent "$LW1" 5 running null lw-01-drain.md lw-08a-config-core.md lw-08b-config-plugins.md lw-08c-config-instructions.md \
  lw-09-headless.md lw-13-replay.md lw-routing.md lw-ci-tests.md lw-routed-edit.md lw-routing-e2e.md lw-spare-1.md
lw_held='"held_for_load":"load overloaded"'
lf_doc "$T/lf/lw1" running null "$(lf_lane L22 lw-01-drain.md held_for_load '[]' "$lw_held")" \
  "$(lf_lane L23 lw-09-headless.md held_for_load '[]' "$lw_held")" "$(lf_lane L24 lw-13-replay.md held_for_load '[]' "$lw_held")"
out="$(lf "$T/lf/lw1" "$LFA/$LW1.md" --write)"
line="$(grep ' fill: running ' "$LFA/$LW1.md" | tail -1)"
has "LW1 the two free slots still name 08a (same files as L22) and 08b (waits on 08a)" "$line" \
  "slot 4: reqs/lw-08a-config-core.md: same files as L22 (reqs/lw-01-drain.md): docs/HOOKS.md (both items declare it) (clears when: it frees once L22 merges); slot 5: reqs/lw-08b-config-plugins.md: waiting on reqs/lw-08a-config-core.md"
has "LW1b the routing item past the free slots is named, sharing dispatch-pr-review.sh with L22" "$line" \
  "lw-routing — same files as L22 (lw-01-drain): scripts/dispatch-pr-review.sh (both items declare it)"
has "LW1c … and 08c, waiting on 08b" "$line" "lw-08c-config-instructions — waiting on lw-08b-config-plugins"
has "LW1d six items wait past the free slots: five named, the sixth counted" "$line" \
  " — 6 more wait: lw-08c-config-instructions — waiting on lw-08b-config-plugins; lw-routing — "
has "LW1e … the rest counted, pointing at the full list" "$line" "; and 1 more (lane-fill --json lists every item)"
hasnt "LW1f a held lane's own item is never in the tail" "$(printf '%s\n' "$line" | sed 's/.* more wait: //')" "lw-01-drain —"
check "LW1g the plain slot lines are unchanged: no tail on stdout (Studio's refill watcher parses them)" \
  "$(printf '%s\n' "$out" | grep -c 'more wait' | tr -d ' ')" "0"
check "LW1h --json .line is the line --write recorded, byte for byte" \
  "$(lf "$T/lf/lw1" "$LFA/$LW1.md" --json | jq -r .line)" "${line#- * }"

# LW2 a reason that names its item with no colon (no_touches: `<item> has no usable ## Touches …`) is named once in
#     the tail: the tail strips a leading `<item> ` as well as `<item>: `. N = 1, g.md takes the slot, so f.md (Touches
#     `unknown`) reads `full` first and gets its own `alone` reason from the second reading.
LW2=automate-2026-12-23-031501; lf_parent "$LW2" 1 running null g.md f.md; lf_doc "$T/lf/lw2" running null
lf "$T/lf/lw2" "$LFA/$LW2.md" --write >/dev/null
line="$(grep ' fill: running ' "$LFA/$LW2.md" | tail -1)"
has "LW2 a no-Touches item past the free slots is named once in the tail" "$line" \
  " — 1 more wait: f — has no usable ## Touches (declared unknown), so it runs alone"
hasnt "LW2b … never named twice (the item path, shortened like every Queue path, after the short name)" "$line" "f — f has"
# LW3 a reason about ANOTHER item (alone_other: a running item has no usable Touches, so it runs alone) keeps that
#     item's name and the waiting item's own short name leads: N = 2, L1 runs f.md (Touches `unknown`), so its one free
#     slot names f.md's reason and both g.md and h.md wait in the tail.
LW3=automate-2026-12-23-031502; lf_parent "$LW3" 2 running null f.md g.md h.md
lf_doc "$T/lf/lw3" running null "$(lf_lane L1 f.md running)"
lf "$T/lf/lw3" "$LFA/$LW3.md" --write >/dev/null
has "LW3 an alone_other reason past the free slots: the waiting item leads, the Touches-less lane's item is named" \
  "$(grep ' fill: running ' "$LFA/$LW3.md" | tail -1)" " — 2 more wait: g — f (L1) has no usable ## Touches, so it runs alone; h — f (L1) has no usable ## Touches, so it runs alone"
# LW4 the cap the docs state is the code's: both result-schema docs say `at most <LF_TAIL_CAP>`
lw_lw="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
lw_cap="$(sed -n 's/^LF_TAIL_CAP=\([0-9][0-9]*\)$/\1/p' "$lw_lw/scripts/automate-lanes.d/fill.sh")"
lw_docs="$lw_lw/docs/result-schemas"
check "LW4 lane-fill-json.md and lane-status-json.md state the tail cap LF_TAIL_CAP sets" \
  "$([ -n "$lw_cap" ] && grep -c "at most $lw_cap named" "$lw_docs/lane-fill-json.md" "$lw_docs/lane-status-json.md" | sed 's/.*://' | paste -sd ' ' -)" "1 1"
