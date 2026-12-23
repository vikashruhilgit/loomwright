declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/22-one-item-one-lane.sh — sourced by test-automate-lanes.sh (its own parent runs; needs only
# 00-shared's fixture: the primary $P with reqs/a.md and reqs/b.md, its origin, the stubs and helpers).
#
# OL — one item, one live lane (run automate-2026-12-17-202218, 2026-12-22). After PR #1286 merged, LW's auto-resume
# coordinator and the host's --resume coordinator both ran the refill: the first cloned L18 on
# review-loop-honours-the-repos-routing (no table row until the clone finished), the second's `lane-create … 18` found
# no L18 row, salvaged the half-made L18 directory as a "leftover" and created L19 on the SAME item. lane-create now
# reserves the item and the lane number under the lane-table lock before it creates anything (`<table>.creating/L<n>`),
# and refuses an item with a live lane, an item or number another live lane-create is making, and an item a scope
# re-gate deferred while the lane it shared files with still holds its slot (L19 → L20, three minutes apart).
echo "-- OL. one item, one live lane: lane-create's reservation and the defer hold"
: "${LOOMWRIGHT_LANES_RESOLVE_BASE:=$HERE/resolve-base-branch.sh}"; export LOOMWRIGHT_LANES_RESOLVE_BASE   # part 01 sets it; kept if already set
ol_parent() { printf '# Automate Run: %s\n\n## Run Config\n- parallel: 5\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Progress\n- 2026-12-22T18:00:00Z run created\n' "$1" > "$P/.supervisor/automate/$1.md"; }
ol_rows() { awk -F'\t' -v i="$2" '$3 == i && $8 != "removed" && $8 != "abandoned"' "$P/.supervisor/automate/$1.lanes" 2>/dev/null | awk 'END { print NR }'; }

# OL1 the live case: two lane-creates of ONE item, started together (two coordinators filling at once) ⇒ exactly one
#     lane; the other is refused before it creates anything
OLA=automate-2026-12-22-182501; ol_parent "$OLA"; OLRF="$P/.supervisor/automate/$OLA.md"; OLL="$T/work/primary-lanes/$OLA"
( run lane-create "$OLRF" reqs/a.md 18 --parallel 5 > "$T/ol1.18" ) & olp1=$!
( run lane-create "$OLRF" reqs/a.md 19 --parallel 5 > "$T/ol1.19" ) & olp2=$!
wait "$olp1" "$olp2"
check "OL1 two concurrent lane-creates of one item ⇒ ONE live lane row on it" "$(ol_rows "$OLA" reqs/a.md)" 1
check "OL1b … exactly one says created, the other is refused naming the item" \
  "$(cat "$T/ol1.18" "$T/ol1.19" | grep -c '^lane-create: L1[89] ' | tr -d ' '):$(cat "$T/ol1.18" "$T/ol1.19" | grep -c 'one item, one live lane' | tr -d ' ')" "1:1"
check "OL1c … no reservation stamp is left behind" "$(ls -A "$P/.supervisor/automate/$OLA.lanes.creating" 2>/dev/null | wc -l | tr -d ' ')" 0
OLW="$(awk -F'\t' '$3 == "reqs/a.md" { print $1 }' "$P/.supervisor/automate/$OLA.lanes")"

# OL2 a live lane holds its item: a later lane-create of it is refused, nothing created; once that lane is abandoned
#     (or removed) the item takes a new lane
out="$(run lane-create "$OLRF" reqs/a.md 20 --parallel 5)"; rc=$?
check "OL2 the item has a live lane ⇒ refused exit 1, no L20 directory, no row" \
  "$rc|$([ -e "$OLL/L20" ] && echo dir || echo none)|$(ol_rows "$OLA" reqs/a.md)" "1|none|1"
has "OL2b … the refusal names the live lane" "$out" "lane-create: refused — reqs/a.md already has a live lane, $OLW (created) — one item, one live lane"
OLTAB="$P/.supervisor/automate/$OLA.lanes"
awk -F'\t' -v OFS='\t' -v l="$OLW" '$1 == l { $8 = "abandoned" } { print }' "$OLTAB" > "$OLTAB.t" && mv "$OLTAB.t" "$OLTAB"
out="$(run lane-create "$OLRF" reqs/a.md 20 --parallel 5)"
has "OL2c the lane abandoned ⇒ the item takes a fresh lane" "$out" "lane-create: L20 "

# OL3 a reservation by a LIVE lane-create (its stamp names a live holder) refuses the same item and the same number,
#     and never salvages that create's half-made directory as a leftover
OLB=automate-2026-12-22-182502; ol_parent "$OLB"; OLRFB="$P/.supervisor/automate/$OLB.md"; OLLB="$T/work/primary-lanes/$OLB"
mkdir -p "$P/.supervisor/automate/$OLB.lanes.creating" "$OLLB/L18/.git"
olh=$$   # this suite's own shell: a holder that stays alive for the whole leg
printf '%s %s\nreqs/a.md\n' "$olh" "$(env LC_ALL=C ps -o lstart= -p "$olh" | tr -s ' ' | sed 's/^ //; s/ $//')" > "$P/.supervisor/automate/$OLB.lanes.creating/L18"
out="$(run lane-create "$OLRFB" reqs/a.md 19 --parallel 5)"; rc=$?
has "OL3 the same item under a live reservation ⇒ refused, naming the other create" "$rc:$out" \
  "1:lane-create: refused — reqs/a.md is being created right now as L18 by another lane-create (pid $olh)"
out="$(run lane-create "$OLRFB" reqs/b.md 18 --parallel 5)"; rc=$?
has "OL3b the same lane number under a live reservation ⇒ refused" "$rc:$out" "1:lane-create: refused — lane L18 is being created right now by another lane-create"
check "OL3c … the half-made L18 directory is not salvaged as a leftover" \
  "$([ -d "$OLLB/L18/.git" ] && echo kept):$(ls "$OLLB/salvage" 2>/dev/null | grep -c leftover | tr -d ' ')" "kept:0"
bash -c 'exit 0' & old=$!; wait "$old"   # a pid that is gone: the stamp's holder is dead
printf '%s Mon Jan  1 00:00:00 2001\nreqs/a.md\n' "$old" > "$P/.supervisor/automate/$OLB.lanes.creating/L18"
rm -rf "$OLLB/L18"
out="$(run lane-create "$OLRFB" reqs/a.md 19 --parallel 5)"
has "OL3d the holder dead ⇒ its stamp is cleared and the item is created" "$out" "lane-create: L19 "
check "OL3e … and only the new lane's row holds it" "$(ol_rows "$OLB" reqs/a.md):$([ -e "$P/.supervisor/automate/$OLB.lanes.creating/L18" ] && echo stale || echo cleared)" "1:cleared"

# OL4 a scope re-gate deferred the item for sharing a file with a lane that still holds its slot (L19 → L20): refused,
#     naming the defer; once that lane leaves (removed) the item takes a lane. The item's OWN earlier lane named on the
#     same line never holds it (L18's line named `L15, L19`, L19 being the item's own duplicate).
OLC=automate-2026-12-22-182503; ol_parent "$OLC"; OLRFC="$P/.supervisor/automate/$OLC.md"
run lane-create "$OLRFC" reqs/b.md 15 --parallel 5 >/dev/null
printf -- '- 2026-12-22T18:51:17Z scope re-gate: L19 defer to next wave — reqs/a.md left unchecked for the next plan-waves (shared scripts/t.sh with L15, L19)\n' >> "$OLRFC"
printf 'L19\t%s\treqs/a.md\t%s-L19\t-\t-\t-\tcreated\t-\t-\n' "$T/none" "$OLC" >> "$P/.supervisor/automate/$OLC.lanes"
awk -F'\t' -v OFS='\t' '$1 == "L19" { $8 = "abandoned" } { print }' "$P/.supervisor/automate/$OLC.lanes" > "$T/olc.t" && mv "$T/olc.t" "$P/.supervisor/automate/$OLC.lanes"
out="$(run lane-create "$OLRFC" reqs/a.md 20 --parallel 5)"; rc=$?
has "OL4 deferred for sharing a file with L15, which still holds its slot ⇒ refused, naming the defer" "$rc:$out" \
  "1:lane-create: refused — reqs/a.md was deferred to the next wave by L19's scope re-gate at 2026-12-22T18:51:17Z for sharing scripts/t.sh with L15 (created), which still holds its slot"
awk -F'\t' -v OFS='\t' '$1 == "L15" { $8 = "removed" } { print }' "$P/.supervisor/automate/$OLC.lanes" > "$T/olc.t" && mv "$T/olc.t" "$P/.supervisor/automate/$OLC.lanes"
has "OL4b L15 removed (its PR merged) ⇒ the deferred item takes a lane" "$(run lane-create "$OLRFC" reqs/a.md 20 --parallel 5)" "lane-create: L20 "
# OL5 a later defer with no `(shared …)` (a no-PR stop's) is the item's last word: it holds nothing
OLD=automate-2026-12-22-182504; ol_parent "$OLD"; OLRFD="$P/.supervisor/automate/$OLD.md"
run lane-create "$OLRFD" reqs/b.md 15 --parallel 5 >/dev/null
printf -- '- 2026-12-22T18:51:17Z scope re-gate: L19 defer to next wave — reqs/a.md left unchecked for the next plan-waves (shared scripts/t.sh with L15)\n- 2026-12-22T19:00:00Z scope re-gate: L21 defer to next wave — reqs/a.md left unchecked for the next plan-waves\n' >> "$OLRFD"
has "OL5 the item's last defer shares nothing ⇒ no hold" "$(run lane-create "$OLRFD" reqs/a.md 22 --parallel 5)" "lane-create: L22 "
# OL6 the defer named two DISTINCT other live lanes (each on its own item): refused in the plural, naming both; once
#     the first is removed, still refused, now in the single-lane wording naming only the second; once both are
#     removed the item takes a lane. One wording helper (_lanes_defer_lanes_words) serves lane-fill and lane-create.
OLE=automate-2026-12-22-182505; OLRFE="$P/.supervisor/automate/$OLE.md"; OLTE="$P/.supervisor/automate/$OLE.lanes"
printf '# Automate Run: %s\n\n## Run Config\n- parallel: 5\n\n## Queue\n- [ ] reqs/a.md\n- [ ] %s\n- [ ] %s\n\n## Progress\n- 2026-12-22T18:00:00Z run created\n' \
  "$OLE" "$(tal_item 3)" "$(tal_item 4)" > "$OLRFE"
run lane-create "$OLRFE" "$(tal_item 3)" 3 --parallel 5 >/dev/null
run lane-create "$OLRFE" "$(tal_item 4)" 4 --parallel 5 >/dev/null
check "OL6 fixture: L3 and L4 are live, each on its own item" "$(ol_rows "$OLE" "$(tal_item 3)"):$(ol_rows "$OLE" "$(tal_item 4)")" "1:1"
printf -- '- 2026-12-22T18:51:17Z scope re-gate: L9 defer to next wave — reqs/a.md left unchecked for the next plan-waves (shared scripts/t.sh with L3, L4)\n' >> "$OLRFE"
out="$(run lane-create "$OLRFE" reqs/a.md 10 --parallel 5)"; rc=$?
has "OL6b two lanes still hold their slots ⇒ refused, naming both in the plural" "$rc:$out" \
  "1:lane-create: refused — reqs/a.md was deferred to the next wave by L9's scope re-gate at 2026-12-22T18:51:17Z for sharing scripts/t.sh with L3 (created), L4 (created), which still hold their slots — it starts once each of L3, L4 merges and is removed (lane-fill names it); nothing created"
awk -F'\t' -v OFS='\t' '$1 == "L3" { $8 = "removed" } { print }' "$OLTE" > "$T/ole.t" && mv "$T/ole.t" "$OLTE"
out="$(run lane-create "$OLRFE" reqs/a.md 10 --parallel 5)"; rc=$?
has "OL6c L3 removed, L4 still live ⇒ still refused, in the single-lane wording naming only L4" "$rc:$out" \
  "1:lane-create: refused — reqs/a.md was deferred to the next wave by L9's scope re-gate at 2026-12-22T18:51:17Z for sharing scripts/t.sh with L4 (created), which still holds its slot — it starts once that lane merges and is removed (lane-fill names it); nothing created"
awk -F'\t' -v OFS='\t' '$1 == "L4" { $8 = "removed" } { print }' "$OLTE" > "$T/ole.t" && mv "$T/ole.t" "$OLTE"
has "OL6d L4 removed too ⇒ the deferred item takes a lane" "$(run lane-create "$OLRFE" reqs/a.md 10 --parallel 5)" "lane-create: L10 "
