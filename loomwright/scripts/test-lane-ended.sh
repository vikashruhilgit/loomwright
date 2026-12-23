#!/usr/bin/env bash
# test-lane-ended.sh — lane-status --json's `end` (automate-lanes.d/ended.sh): why a removed / abandoned lane that
# did not land ended, and what became of its item, read without parsing prose on the client side.
#
# WHY THIS EXISTS (run automate-2026-12-17-202218, 2026-12-22/23): Studio's Lanes page showed L16 and L18-L21 as
# plain `abandoned`, which reads as dropped work. None was: L16 was deferred after its no-PR stop and L17 then
# merged its item as #1286; L18-L21 were each deferred by the scope re-gate (AUT-OVERLAP) because they shared
# loomwright/scripts/test-dispatch-pr-review.sh with L15, whose PR #1284 then merged, and the item stayed queued.
#
# Fixture: a scratch primary whose parent run file holds that run's Queue rows and `## Progress` lines, verbatim in
# wording (paths kept, other lines left out), and a status document built by hand with the run's lane rows, so the
# reader is checked alone (the writers are checked where they run: test-automate-lanes.d/08-scope-regate.sh SE*).
#
# CHECKED:
#   (R1) the defer loop, replayed: L18 deferred (AUT-OVERLAP), blocker L15 (PR #1284) and L19 with six files, the
#        blocker cleared, the item requeued and retried as L21; L19/L20 one file, L21 no later lane.
#        R1h: lane-status-json.md's `end` example is this reading, byte for byte.
#   (R2) a defer, then done by a later lane: L16 deferred (no_pr_stop), item done_by L17 (#1286).
#   (R3) a landed lane (L15, L17) and a live lane (L22) carry `end: null`.
#   (R4) a real stop: the owner's LP-SCOPE Stop (drop) reads stopped, item dropped (Queue row `# skipped:`).
#   (R5) no record and no line: a removed lane whose salvaged run file parked escalated reads failed; one removed
#        while another lane landed its item reads superseded.
#   (R6) a record wins over the lines (`source: "record"`), and a corrupt record falls back to them (fail-SAFE).
#        R6c: a record whose reason_code names several gates ("LP-SCOPE, AUT-OVERLAP") reads the most specific one.
#        R6d: records for two lanes (L19, L20) both read `source: "record"` in one call (the merge keeps each one).
#        R6e: L20's record merge forced to fail (a jq wrapper) ⇒ L19 still reads record, L20 progress, in one call.
#   (R7) a closed PR abandoned by --abandon reads stopped / pr_closed, item dropped.
#   (R8) fail-SAFE: an unreadable parent run file still gives each ended lane an `end`; a document that is not JSON
#        comes back unchanged.
#   (R9) fate precedence: an abandoned (L40) or dropped (L42) lane whose item another lane landed reads item done_by
#        that lane and its PR, outcome still stopped; a companion read `merged` but hand_merged `held` (L45) has not
#        landed (L44 requeued, not superseded), and the same companion with hand_merged null (L47) has (L46 superseded).
#        R9d: a companion reading awaiting_go (merged and closed out, Queue row not yet swept) has landed too: a
#        deferred (L48) or dropped (L50) lane on its item reads done_by L49 / L51, as _lanes_end_remove_kind does.
#   MUTATION CONTROL (RM): the record reader disabled ⇒ R6 reads `progress`, so R6 sees the record.
#   MUTATION CONTROL (RM2): the merge reset back to `|| recs="{}"` ⇒ R6e reads L19 progress, so R6e sees the reset.
# NOT CHECKED: the lane-status plumbing (09-status-json); the writers (08-scope-regate SE*, this file's W*).
# usage: test-lane-ended.sh. bash 3.2 + BSD userland; jq. Exit 0 = pass, 1 = fail.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LANES="$HERE/automate-lanes.sh"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "got [$2] want [$3]"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/test-lane-ended.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
P="$T/primary"; R=automate-2026-12-17-202218; LR="$T/primary-lanes/$R"
mkdir -p "$P/.supervisor/automate" "$LR/salvage"
RF="$P/.supervisor/automate/$R.md"
Q=.supervisor/requirements
ROUTING="$Q/2026-12-06-090001-review-loop-honours-the-repos-routing.md"
GUARD="$Q/archive-approved/07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed.md"
BUDGET="$Q/generic-claim-budget/2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md"
DRAIN="$Q/archive-approved/01-drain-refuses-to-heal-a-pr-that-changes-instruction-files.md"
CFG="$Q/archive-approved/08c-config-check-instruction-files.md"
ESC="$Q/2026-12-06-090002-review-loop-can-read-ci-and-run-tests.md"
SUP="$Q/2026-12-06-090004-provider-check-gives-the-same-answer-twice.md"
SH6="docs/evidence/review-loop-honours-routing.md, loomwright/scripts/dispatch-pr-review.sh, loomwright/scripts/resolve-routing.sh, loomwright/scripts/test-dispatch-pr-review.sh, loomwright/scripts/test-resolve-routing.sh, loomwright/skills/review-heal/SKILL.md"
SV="<primary>-lanes/$R/salvage"
FA="$Q/2026-12-23-000001-fate-abandoned-but-landed.md"
FD="$Q/2026-12-23-000002-fate-dropped-but-landed.md"
FH="$Q/2026-12-23-000003-fate-companion-merged-held.md"
FM="$Q/2026-12-23-000004-fate-companion-merged.md"
FG="$Q/2026-12-23-000005-fate-companion-awaiting-go.md"
FGD="$Q/2026-12-23-000006-fate-dropped-companion-awaiting-go.md"
cat > "$RF" <<EOF
# Automate Run: all open items backlog (2026-12-05)
## Status: running
## Queue
- [x] $BUDGET
- [ ] $DRAIN
- [x] $GUARD
- [x] $CFG  # skipped: stopped by the scope re-gate (LP-SCOPE)
- [ ] $ROUTING
- [ ] $ESC
- [x] $SUP
- [ ] $FA
- [x] $FD  # skipped: stopped by the scope re-gate (LP-SCOPE)
- [ ] $FH
- [ ] $FM
- [ ] $FG
- [x] $FGD  # skipped: stopped by the scope re-gate (LP-SCOPE)
## Current
- wave: null
## Progress
- lane abandoned: L16 ($R-L16) — deferred to the next wave by the owner after its no-PR stop; salvage kept at $SV/L16-deferred-20261222T132632Z-47130
- 2026-12-22T13:26:34Z scope re-gate: L16 defer to next wave — $GUARD left unchecked for the next plan-waves
- fleet closeout: L17 $GUARD done (PR https://github.com/vikashruhilgit/loomwright/pull/1286)
- 2026-12-22T18:49:17Z scope re-gate: L18 answered AUT-OVERLAP: Defer to next wave (by manager, auto mode, via studio-manager)
- lane abandoned: L18 ($R-L18) — deferred to the next wave by the scope re-gate (AUT-OVERLAP); salvage kept at $SV/L18-deferred-20261222T184919Z-31789
- 2026-12-22T18:49:21Z scope re-gate: L18 defer to next wave — $ROUTING left unchecked for the next plan-waves (shared $SH6 with L15, L19)
- lane abandoned: L19 ($R-L19) — deferred to the next wave by the scope re-gate (AUT-OVERLAP); salvage kept at $SV/L19-deferred-20261222T185115Z-61193
- 2026-12-22T18:51:17Z scope re-gate: L19 defer to next wave — $ROUTING left unchecked for the next plan-waves (shared loomwright/scripts/test-dispatch-pr-review.sh with L15)
- lane abandoned: L20 ($R-L20) — deferred to the next wave by the scope re-gate (AUT-OVERLAP); salvage kept at $SV/L20-deferred-20261223T000741Z-27394
- 2026-12-23T00:07:45Z scope re-gate: L20 defer to next wave — $ROUTING left unchecked for the next plan-waves (shared loomwright/scripts/test-dispatch-pr-review.sh with L15)
- lane abandoned: L21 ($R-L21) — deferred to the next wave by the scope re-gate (AUT-OVERLAP); salvage kept at $SV/L21-deferred-20261223T020200Z-18769
- 2026-12-23T02:02:02Z scope re-gate: L21 defer to next wave — $ROUTING left unchecked for the next plan-waves (shared loomwright/scripts/test-dispatch-pr-review.sh with L15)
- fleet closeout: L15 $BUDGET done (PR https://github.com/vikashruhilgit/loomwright/pull/1284)
- lane abandoned: L25 ($R-L25) — deferred to the next wave by the scope re-gate (LP-SCOPE); salvage kept at $SV/L25-deferred-20261223T030000Z-1
- 2026-12-23T03:00:01Z scope re-gate: L25 drop — $CFG checked off, stopped by the scope re-gate (LP-SCOPE)
- lane abandoned: L29 ($R-L29) — state gone; salvage kept at $SV/L29-removed-20261223T040000Z-2
- lane abandoned: L40 ($R-L40) — state gone; salvage kept at $SV/L40-removed-20261223T050000Z-3
- lane abandoned: L42 ($R-L42) — deferred to the next wave by the scope re-gate (LP-SCOPE); salvage kept at $SV/L42-deferred-20261223T050100Z-4
- 2026-12-23T05:01:01Z scope re-gate: L42 drop — $FD checked off, stopped by the scope re-gate (LP-SCOPE)
- lane abandoned: L48 ($R-L48) — deferred to the next wave by the owner after its no-PR stop; salvage kept at $SV/L48-deferred-20261223T060000Z-5
- 2026-12-23T06:00:01Z scope re-gate: L48 defer to next wave — $FG left unchecked for the next plan-waves
- lane abandoned: L50 ($R-L50) — deferred to the next wave by the scope re-gate (LP-SCOPE); salvage kept at $SV/L50-deferred-20261223T060100Z-6
- 2026-12-23T06:01:01Z scope re-gate: L50 drop — $FGD checked off, stopped by the scope re-gate (LP-SCOPE)
EOF
# the status document lane-status builds, reduced to the keys the reader uses
lane() { # <lane> <item> <state> <outcome|null> <pr|null> [<run_status> <pause_reason> [<hand_merged>]]
  jq -n -c --arg l "$1" --arg i "$2" --arg s "$3" --arg o "$4" --arg p "$5" --arg rs "${6:-}" --arg pz "${7:-}" --arg hm "${8:-}" --arg path "$LR/$1" \
    'def n: if . == "" or . == "null" then null else . end;
     {lane: $l, path: $path, item: $i, state: $s, outcome: ($o | n), pr: ($p | n), run_status: ($rs | n), pause_reason: ($pz | n), hand_merged: ($hm | n)}'
}
PRU=https://github.com/vikashruhilgit/loomwright/pull
DOC="$( { lane L15 "$BUDGET" removed done "$PRU/1284" done null
  lane L16 "$GUARD" abandoned abandoned null
  lane L17 "$GUARD" removed done "$PRU/1286" done null
  for n in 18 19 20 21; do lane "L$n" "$ROUTING" abandoned abandoned null; done
  lane L22 "$DRAIN" running null null running null
  lane L25 "$CFG" abandoned abandoned null
  lane L26 "$ESC" removed removed null escalated escalated
  lane L27 "$SUP" removed removed null running null
  lane L28 "$SUP" removed done "$PRU/1300" done null
  lane L29 "$ESC" abandoned abandoned "$PRU/1301" escalated gone
  lane L40 "$FA" abandoned abandoned "$PRU/1310" escalated gone
  lane L41 "$FA" removed done "$PRU/1311" done null
  lane L42 "$FD" abandoned abandoned null
  lane L43 "$FD" removed done "$PRU/1313" done null
  lane L44 "$FH" removed removed null running null
  lane L45 "$FH" merged null "$PRU/1315" done null held
  lane L46 "$FM" removed removed null running null
  lane L47 "$FM" merged null "$PRU/1317" done null
  lane L48 "$FG" abandoned abandoned null
  lane L49 "$FG" awaiting_go null "$PRU/1319" running awaiting_go
  lane L50 "$FGD" abandoned abandoned null
  lane L51 "$FGD" awaiting_go null "$PRU/1321" running awaiting_go; } | jq -s -c '{schema_version: 1, lanes: .}')"

endof() { ( . "$LANES"; _lanes_end_doc "$1" "$P" "$R" ) | jq -c --arg l "$2" '.lanes[] | select(.lane == $l) | .end'; }
OUT="$( ( . "$LANES"; _lanes_end_doc "$DOC" "$P" "$R" ) )"
e() { jq -c --arg l "$1" '.lanes[] | select(.lane == $l) | .end' <<<"$OUT"; }

echo "== R1 the defer loop (L18-L21 on one item, L15's PR holding a shared file)"
check "R1a L18: deferred by AUT-OVERLAP, read from the run file's lines" \
  "$(e L18 | jq -r '[.outcome, .reason_code, .source] | join("|")')" "deferred|AUT-OVERLAP|progress"
check "R1b L18's blocker: L15 with its PR and L19 (no PR), six files, cleared (L15 landed, L19 ended)" \
  "$(e L18 | jq -c '[.blocker.lanes, (.blocker.paths | length), .blocker.cleared]')" \
  "[[{\"lane\":\"L15\",\"pr\":\"$PRU/1284\"},{\"lane\":\"L19\",\"pr\":null}],6,true]"
check "R1c L18's item requeued and retried as L21 (the newest later lane on it); clears_when in the fill's words" \
  "$(e L18 | jq -c '[.item_fate, .clears_when]')" '[{"state":"requeued","lane":"L21","pr":null},"it frees once L15 and L19 merge"]'
check "R1d L18's salvage is the absolute path (the line's <primary> expanded)" \
  "$(e L18 | jq -r .salvage)" "$T/primary-lanes/$R/salvage/L18-deferred-20261222T184919Z-31789"
check "R1e L18's reason is one plain-words line naming the lanes and the first file" \
  "$(e L18 | jq -r .reason)" "Deferred to a later wave: it changes the same files as L15 and L19 (docs/evidence/review-loop-honours-routing.md and 5 more)"
check "R1f L20: one shared file with L15; clears once L15 merges; retried as L21" \
  "$(e L20 | jq -c '[.blocker.paths, .clears_when, .item_fate.lane]')" '[["loomwright/scripts/test-dispatch-pr-review.sh"],"it frees once L15 merges","L21"]'
check "R1g L21, the last defer: requeued with no later lane yet" "$(e L21 | jq -c .item_fate)" '{"state":"requeued","lane":null,"pr":null}'
DOCEX="$(awk '/^\*\*Example\*\* — run automate-2026-12-17-202218.s L20/ { on = 1; next } on && /^\{/ { print; exit }' "$HERE/../docs/result-schemas/lane-status-json.md")"
check "R1h lane-status-json.md's \`end\` example is L20's reading here, byte for byte (scratch root as <T>)" \
  "$(e L20 | sed "s#$T#<T>#g")" "$DOCEX"

echo "== R2 a defer, then done by a later lane (L16 -> L17 / #1286)"
check "R2a L16: deferred after its no-PR stop, no blocker" \
  "$(e L16 | jq -c '[.outcome, .reason_code, .blocker]')" '["deferred","no_pr_stop",null]'
check "R2b L16's item done_by L17 with its PR" "$(e L16 | jq -c .item_fate)" "{\"state\":\"done_by\",\"lane\":\"L17\",\"pr\":\"$PRU/1286\"}"
check "R2c L16's reason and clears_when" "$(e L16 | jq -r '.reason + " | " + .clears_when')" \
  "Deferred to a later wave after its plan stopped with no PR | the owner refines the requirement; the next plan-waves plans it again"

echo "== R3 landed and live lanes carry no end"
check "R3 L15, L17 (removed, done) and L22 (running) read end null" "$(e L15)|$(e L17)|$(e L22)" "null|null|null"

echo "== R4 a real stop (the owner's LP-SCOPE Stop)"
check "R4 L25: stopped, LP-SCOPE, item dropped (its Queue row # skipped), no clears_when" \
  "$(e L25 | jq -c '[.outcome, .reason_code, .item_fate.state, .clears_when, .reason]')" \
  '["stopped","LP-SCOPE","dropped",null,"Stopped by the owner; the item is checked off as skipped"]'

echo "== R5 no record and no line: the salvaged park, or superseded"
check "R5a L26 (removed, parked escalated): failed, read from its run file, item requeued" \
  "$(e L26 | jq -c '[.outcome, .reason_code, .source, .item_fate.state]')" '["failed","escalated","run_file","requeued"]'
check "R5b L27 (removed while L28 landed its item): superseded by L28" \
  "$(e L27 | jq -c '[.outcome, .item_fate.lane, .reason]')" '["superseded","L28","Removed: L28 finished the same item"]'

echo "== R6 the record wins; a corrupt record falls back"
jq -n -c --arg sv "$LR/salvage/L20-deferred-x" '{schema_version: 1, lane: "L20", item: "x", at: "2026-12-23T00:07:44Z", via: "defer",
  outcome: "deferred", reason_code: "AUT-OVERLAP", blocker: {lanes: ["L15"], paths: ["a.sh", "b.sh"]}, salvage: $sv}' > "$LR/L20.ended.json"
check "R6a L20 with a record: source record, its blocker paths and salvage" \
  "$(endof "$DOC" L20 | jq -c '[.source, .blocker.paths, .salvage]')" "[\"record\",[\"a.sh\",\"b.sh\"],\"$LR/salvage/L20-deferred-x\"]"
cp "$LR/L20.ended.json" "$T/good.json"
printf '{"schema_version": 1, "lane": ' > "$LR/L20.ended.json"
check "R6b a corrupt record ⇒ the run file's lines again (fail-SAFE)" "$(endof "$DOC" L20 | jq -r .source)" progress
cp "$T/good.json" "$LR/L20.ended.json"
cp "$LANES" "$T/al.sh"; cp -R "$HERE/automate-lanes.d" "$T/automate-lanes.d"; cp "$HERE"/resolve-loomwright-root.sh "$T/" 2>/dev/null
sed -i.bak 's/\[ -s "\$f" \] && jq -e/[ -s "$f.off" ] \&\& jq -e/' "$T/automate-lanes.d/ended.sh"
if ! cmp -s "$HERE/automate-lanes.d/ended.sh" "$T/automate-lanes.d/ended.sh"; then
  check "RM the record reader disabled ⇒ R6a reads progress (the check sees the record)" \
    "$( ( . "$T/al.sh"; _lanes_end_doc "$DOC" "$P" "$R" ) | jq -r '.lanes[] | select(.lane == "L20") | .end.source')" progress
else bad "RM the mutant did not apply"; fi
jq -n -c '{schema_version: 1, lane: "L19", item: "x", at: "2026-12-23T00:07:44Z", via: "defer", outcome: "deferred",
  reason_code: "LP-SCOPE, AUT-OVERLAP", blocker: {lanes: ["L15"], paths: ["a.sh"]}, salvage: null}' > "$LR/L19.ended.json"
check "R6c L19's record names two gates (LP-SCOPE, AUT-OVERLAP) ⇒ reason_code AUT-OVERLAP and the shared-files reason" \
  "$(endof "$DOC" L19 | jq -c '[.reason_code, (.reason | startswith("Deferred to a later wave: it changes the same files as"))]')" '["AUT-OVERLAP",true]'
check "R6d records for L19 and L20 both read source record in one call" \
  "$( ( . "$LANES"; _lanes_end_doc "$DOC" "$P" "$R" ) | jq -r '[.lanes[] | select(.lane == "L19" or .lane == "L20") | .end.source] | join("|")')" "record|record"
# R6e: both records are valid (they pass the `jq -e` check), but a jq wrapper fails the per-lane merge
# (`--slurpfile`) for L20 only. Lanes run in document order, so L19's record is already merged when L20's fails.
REALJQ="$(command -v jq)"; mkdir -p "$T/jqfail"
cat > "$T/jqfail/jq" <<EOF
#!/bin/bash
sf=0; l20=0
for a in "\$@"; do
  case "\$a" in --slurpfile) sf=1 ;; *L20.ended.json) l20=1 ;; esac
done
[ "\$sf" = 1 ] && [ "\$l20" = 1 ] && exit 1
exec "$REALJQ" "\$@"
EOF
chmod +x "$T/jqfail/jq"
srcs() { ( PATH="$T/jqfail:$PATH"; . "$1"; _lanes_end_doc "$DOC" "$P" "$R" ) \
  | jq -r '[.lanes[] | select(.lane == "L19" or .lane == "L20") | .end.source] | join("|")'; }
check "R6e L20's record merge fails ⇒ L19 keeps its record, L20 falls back to the lines (one call)" "$(srcs "$LANES")" "record|progress"
mkdir -p "$T/rm2"; cp "$LANES" "$T/rm2/al.sh"; cp -R "$HERE/automate-lanes.d" "$T/rm2/automate-lanes.d"
cp "$HERE"/resolve-loomwright-root.sh "$T/rm2/" 2>/dev/null
sed -i.bak 's/ && \[ -n "\$nr" \] && recs="\$nr"/ \&\& recs="$nr" || recs="{}"/' "$T/rm2/automate-lanes.d/ended.sh"
if ! cmp -s "$HERE/automate-lanes.d/ended.sh" "$T/rm2/automate-lanes.d/ended.sh"; then
  check "RM2 a failed merge resets every record (the old \`|| recs=\"{}\"\`) ⇒ R6e sees L19 read progress" \
    "$(srcs "$T/rm2/al.sh")" "progress|progress"
else bad "RM2 the mutant did not apply"; fi
rm -f "$LR/L19.ended.json" "$LR/L20.ended.json"

echo "== R7 a closed PR, abandoned"
check "R7 L29: stopped, pr_closed, item dropped" "$(e L29 | jq -c '[.outcome, .reason_code, .item_fate.state]')" '["stopped","pr_closed","dropped"]'

echo "== R9 fate precedence: another lane landing the item wins over dropped; a held merge has not landed"
check "R9a L40 (--abandon, PR closed) whose item L41 landed: outcome stays stopped, item done_by L41 with its PR" \
  "$(e L40 | jq -c '[.outcome, .reason_code, .item_fate]')" "[\"stopped\",\"pr_closed\",{\"state\":\"done_by\",\"lane\":\"L41\",\"pr\":\"$PRU/1311\"}]"
check "R9a L40's reason names its closed PR, not the item's fate" \
  "$(e L40 | jq -r .reason)" "Stopped: its PR was closed without merging, and the lane was abandoned"
check "R9a' L42 (drop, Queue row # skipped:) whose item L43 landed: outcome stays stopped, item done_by L43 with its PR" \
  "$(e L42 | jq -c '[.outcome, .item_fate]')" "[\"stopped\",{\"state\":\"done_by\",\"lane\":\"L43\",\"pr\":\"$PRU/1313\"}]"
check "R9a' L42's reason names L43 finishing the item, not \"checked off as skipped\"" \
  "$(e L42 | jq -r .reason)" "Stopped by the owner, but L43 finished the same item"
check "R9b L44 whose only companion L45 reads merged but hand_merged held: requeued, outcome stopped (not superseded)" \
  "$(e L44 | jq -c '[.outcome, .item_fate.state]')" '["stopped","requeued"]'
check "R9b' control: L46 whose only companion L47 reads merged, hand_merged null: done_by L47, superseded" \
  "$(e L46 | jq -c '[.outcome, .item_fate]')" "[\"superseded\",{\"state\":\"done_by\",\"lane\":\"L47\",\"pr\":\"$PRU/1317\"}]"
check "R9c the merged companions carry no end (they landed or are live, not gone)" "$(e L45)$(e L47)" "nullnull"
check "R9d L48 (deferred, Queue row open) whose companion L49 reads awaiting_go (merged, closed out, sweep not run): done_by L49" \
  "$(e L48 | jq -c '[.outcome, .item_fate]')" "[\"deferred\",{\"state\":\"done_by\",\"lane\":\"L49\",\"pr\":\"$PRU/1319\"}]"
check "R9d' L50 (drop) whose companion L51 reads awaiting_go: stopped, done_by L51, the reason names L51" \
  "$(e L50 | jq -c '[.outcome, .item_fate, .reason]')" \
  "[\"stopped\",{\"state\":\"done_by\",\"lane\":\"L51\",\"pr\":\"$PRU/1321\"},\"Stopped by the owner, but L51 finished the same item\"]"
check "R9d'' the awaiting_go companions carry no end (live, not gone)" "$(e L49)$(e L51)" "nullnull"

echo "== R8 fail-SAFE"
check "R8a no parent run file ⇒ L18 still has an end, from its (null) park: stopped, requeued" \
  "$( ( . "$LANES"; _lanes_end_doc "$DOC" "$P" no-such-run ) | jq -c '.lanes[] | select(.lane == "L18") | [.end.outcome, .end.source, .end.item_fate.state]')" \
  '["stopped","run_file","requeued"]'
check "R8b a document that is not JSON comes back unchanged" "$( ( . "$LANES"; _lanes_end_doc 'not json' "$P" "$R" ) )" "not json"
check "R8c every other key of every lane is unchanged (end is the only addition)" \
  "$(jq -c '[.lanes[] | del(.end)]' <<<"$OUT")" "$(jq -c '.lanes' <<<"$DOC")"

echo "== W the plain lane-remove kind"
kind() { ( . "$LANES"; _lanes_end_remove_kind "$1" "$2" ) | tr '\t' '|'; }
check "W1 --stop of a live process ⇒ stopped|owner_stop" "$(kind running 1)" "stopped|owner_stop"
check "W2 a lane read escalated ⇒ failed|escalated" "$(kind escalated 0)" "failed|escalated"
check "W3 a landed lane (merged / awaiting_go / done) ⇒ no record" "$(kind merged 0)$(kind awaiting_go 0)$(kind done 0)" ""
check "W4 a lane read awaiting_merge ⇒ stopped|awaiting_merge" "$(kind awaiting_merge 0)" "stopped|awaiting_merge"
check "W5 a landed lane after --stop of a live process ⇒ no record (landed wins)" "$(kind merged 1)$(kind awaiting_go 1)$(kind done 1)" ""

echo
echo "test-lane-ended: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
