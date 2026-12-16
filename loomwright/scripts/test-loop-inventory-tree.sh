#!/usr/bin/env bash
# run-self-tests: early
# (ci-local.sh early phase: the checker on the real tree takes under 1 s, the two-branch legs a few seconds)
# test-loop-inventory-tree.sh — the loop-inventory checker on this tree, in scripts/ci-local.sh's EARLY phase,
# plus the two-branch id-collision fixture that shows why it has to be there.
#
# WHY THIS EXISTS (run automate-2026-12-09-005520, wave 7, 2026-12-16): wave-build ran the full local CI on
# the merged wave tree for 68 min and stopped on 1 red test of 269. main had gained AL-660 in
# automate-loop.md (37526711, the #1213 follow-up) after lane L19 parked ready with its own AL-660 (PR #1208,
# head c3dd1801). Each branch was green alone; the merge was textually clean (both bumped `- rows:` to the
# same value), so only test-loop-inventory.sh caught the duplicate id, and it ran in the pool, not early.
# That test is ~20-30 s because of its fixture legs, too slow for the early set's "seconds" contract
# (loomwright/scripts/run-self-tests.sh, the `early` marker). This file runs only the checker
# (`test-loop-inventory.sh --root`, under 1 s) on the real tree, early, so a wave tree with a duplicate id
# fails ci-local in seconds. test-loop-inventory.sh keeps every fixture leg of the checker itself.
#
# CHECKED:
#   (T)  the real tree: `test-loop-inventory.sh --root <plugin root>` exits 0.
#   (E)  this file is in ci-local's early set: `run-self-tests.sh --select-marked early` selects it.
#        MUTATION CONTROL (EM): a copy without the marker line is not selected.
#   (C)  two-branch collision, in a scratch git repo holding a copy of the inventory and the prose it lists:
#        (C0) the base is green; (C1) a `main` branch adds the next free id as a clone of the table's last non-GAP
#        row of the first non-GAP row's kind and bumps the counts; green alone; (C2) a `lane` branch from the
#        same base adds the SAME id as a clone of that first row and bumps the counts; green alone (rows are picked by position, never by
#        name, so an inventory edit can't break the fixture); (C3) `git merge` is clean, and the checker on
#        the merged tree is red naming `FAIL <id>: duplicate id (automate-loop and automate-loop)` and the
#        rows count. MUTATION CONTROL (CM): the merged tree with main's row (the second row carrying the id) renumbered to the next id
#        and the counts fixed is green, so (C3)'s red is the collision and nothing else in the merge.
# NOT CHECKED: what ci-local does with an early entry (scripts/test-ci-local.sh (E*)); the checker's own
# rules (test-loop-inventory.sh).
# usage: test-loop-inventory-tree.sh. Static: bash 3.2 + BSD userland; git for the fixture only (local, no
# network). Exit 0 = pass, 1 = fail.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
export LC_ALL=C
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$HERE/$(basename "${BASH_SOURCE[0]}")"
PLUGIN="$(cd "$HERE/.." && pwd)"
REPO="$(cd "$PLUGIN/.." && pwd)"
CHECKER="$HERE/test-loop-inventory.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
finish() { echo "RESULT: $pass/$((pass+fail)) passed"; [ "$fail" -eq 0 ]; exit $?; }

echo "== (T) the real tree"
out="$(bash "$CHECKER" --root "$PLUGIN" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then ok "(T) loop-inventory checker green on $PLUGIN"
else no "(T) loop-inventory checker red on the real tree (rc=$rc):"; printf '%s\n' "$out" | grep '^FAIL' | sed -n '1,20p'; fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT

echo "== (E) early set"
sel="$(bash "$HERE/run-self-tests.sh" --select-marked early "$SELF")"
if [ "$sel" = "$SELF" ]; then ok "(E) run-self-tests.sh --select-marked early selects this file"
else no "(E) want this file selected for ci-local's early phase, got '${sel}'"; fi
grep -vx '# run-self-tests: early' "$SELF" > "$TMP/unmarked.sh"
if [ -s "$TMP/unmarked.sh" ] && ! cmp -s "$SELF" "$TMP/unmarked.sh"; then
  sel="$(bash "$HERE/run-self-tests.sh" --select-marked early "$TMP/unmarked.sh")"
  if [ -z "$sel" ]; then ok "(EM) mutation control: without the marker line the copy is not selected"
  else no "(EM) a copy without the marker was still selected: '$sel'"; fi
else no "(EM) the unmarked mutant is empty or unchanged (is the marker line gone?)"; fi

echo "== (C) two branches, one next id"
W="$TMP/repo"
mkdir -p "$W/loomwright/docs" "$W/loomwright/skills" || { no "(C) fixture: mkdir"; finish; }
cp -R "$PLUGIN/docs/loop-inventory" "$W/loomwright/docs/" && cp -R "$PLUGIN/agents" "$PLUGIN/commands" "$W/loomwright/" \
  || { no "(C) fixture: could not copy the inventory and prose"; finish; }
if [ -d "$PLUGIN/docs/rationale" ]; then cp -R "$PLUGIN/docs/rationale" "$W/loomwright/docs/" || { no "(C) fixture: rationale"; finish; }; fi
for d in automate-loop self-heal-advisory async-orchestration review-heal autonomous-loop supervisor-readiness; do
  cp -R "$PLUGIN/skills/$d" "$W/loomwright/skills/" || { no "(C) fixture: skills/$d"; finish; }
done
# The two scripts folders are symlinks to the real ones: the checker only reads them (script: cells' case arms,
# test cells' existence) and no leg here writes through them.
ln -s "$PLUGIN/scripts" "$W/loomwright/scripts" && ln -s "$REPO/scripts" "$W/scripts" || { no "(C) fixture: scripts symlinks"; finish; }

g() { git -C "$W" -c user.name=fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false "$@"; }
check() { out="$(bash "$CHECKER" --root "$W/loomwright" 2>&1)"; rc=$?; }
INV="$W/loomwright/docs/loop-inventory/automate-loop.md"

g init -q -b main && g add -A && g commit -qm base || { no "(C) fixture: git init/commit"; finish; }
check
if [ "$rc" -eq 0 ]; then ok "(C0) base tree green"; else no "(C0) base tree red (rc=$rc)"; sed -n '1,6p' <<<"$out"; finish; fi

next_id() {  # the first free AL id above every AL id in the file
  awk '/^\| AL-[0-9]+ \|/ { n = substr($2, 4) + 0; if (n > m) m = n } END { printf "AL-%03d\n", m + 1 }' "$INV"
}
# add_row <first|last> <new id> <kind> — clone the first (or last) non-GAP row of kind <kind> (any file) under
# <new id>, right after it, and bump `- rows:` and `- <kind>:` by one. Generic on purpose: the fixture names no
# row, so an edit to the live inventory can't break it. The two branches clone the first and the last row of ONE
# kind, so their inserts sit far apart and their Counts edits are identical: the merge is clean, as in the live
# case. A table with fewer than two such rows fails loudly (the edit is refused).
add_row() {
  awk -v w="$1" -v id="$2" -v kind="$3" '
    function hit(l,  c) { if (l !~ /^\| AL-[0-9]+ \|/ || l ~ /\| GAP \|[ ]*$/) return 0; split(l, c, " \\| "); return c[6] == kind }
    FNR == NR { if (hit($0)) { m++; last = FNR }; next }
    m >= 2 && !done && hit($0) && (w == "first" || FNR == last) { print; r = $0; sub(/^\| AL-[0-9]+ \|/, "| " id " |", r); print r; done = 1; next }
    /^- rows: [0-9]+$/ { $3 = $3 + 1 }
    $0 ~ ("^- " kind ": [0-9]+$") { $3 = $3 + 1 }
    { print }
    END { if (!done) exit 3 }' "$INV" "$INV" > "$INV.new" && ! cmp -s "$INV" "$INV.new" && mv "$INV.new" "$INV"
}
# first_kind — the kind cell of the table's first non-GAP row.
first_kind() { awk '/^\| AL-[0-9]+ \|/ && $0 !~ /\| GAP \|[ ]*$/ { split($0, c, " \\| "); print c[6]; exit }' "$INV"; }
# row_kind <id> <occurrence> — the kind cell of the n-th row carrying <id>.
row_kind() { awk -v id="$1" -v k="$2" 'index($0, "| " id " |") == 1 && ++n == k + 0 { split($0, c, " \\| "); print c[6]; exit }' "$INV"; }

ID="$(next_id)"; KIND="$(first_kind)"
g checkout -q -b lane main || { no "(C) fixture: branch lane"; finish; }
add_row first "$ID" "$KIND" && g commit -qam "lane: $ID (clone of the first $KIND row)" || { no "(C2) could not add $ID on lane"; finish; }
check
if [ "$rc" -eq 0 ]; then ok "(C2) lane branch alone green with $ID"; else no "(C2) lane branch alone red (rc=$rc)"; sed -n '1,6p' <<<"$out"; fi

g checkout -q main && add_row last "$ID" "$KIND" && g commit -qam "main: $ID (clone of the last $KIND row)" || { no "(C1) could not add $ID on main"; finish; }
check
if [ "$rc" -eq 0 ]; then ok "(C1) main branch alone green with $ID"; else no "(C1) main branch alone red (rc=$rc)"; sed -n '1,6p' <<<"$out"; fi

rows="$(awk '/^- rows: [0-9]+$/ {print $3}' "$INV")"
if g merge -q --no-edit lane >/dev/null 2>&1; then ok "(C3) git merge of lane into main is clean (no conflict to stop on)"
else no "(C3) git merge conflicted — the fixture no longer models the live case"; g merge --abort >/dev/null 2>&1; finish; fi
check
dup="$(grep -F "FAIL $ID: duplicate id (automate-loop and automate-loop)" <<<"$out")"
cnt="$(grep -F "FAIL automate-loop: ## Counts says '- rows: $rows' but the table has $((rows + 1))" <<<"$out")"
if [ "$rc" -ne 0 ] && [ -n "$dup" ] && [ -n "$cnt" ]; then ok "(C3) merged tree red — $dup; $cnt"
else no "(C3) merged tree: want a non-zero exit, the duplicate-id line and the rows-count line (rc=$rc)"; sed -n '1,8p' <<<"$out"; fi

# (CM) renumber main's copy (the second row carrying $ID: main cloned the last row, the lane the first) and fix the counts: green again.
ID2="$(awk '/^\| AL-[0-9]+ \|/ { n = substr($2, 4) + 0; if (n > m) m = n } END { printf "AL-%03d\n", m + 1 }' "$INV")"
K2="$(row_kind "$ID" 2)"
awk -v id="$ID" -v id2="$ID2" -v kind="$K2" '
  index($0, "| " id " |") == 1 { k++; if (k == 2) sub("^\\| " id " \\|", "| " id2 " |") }
  /^- rows: [0-9]+$/ { $3 = $3 + 1 }
  kind != "" && $0 ~ ("^- " kind ": [0-9]+$") { $3 = $3 + 1 }
  { print }' "$INV" > "$INV.new"
if [ -s "$INV.new" ] && ! cmp -s "$INV" "$INV.new"; then
  mv "$INV.new" "$INV"; check
  if [ "$rc" -eq 0 ]; then ok "(CM) mutation control: main's row renumbered to $ID2 + counts fixed ⇒ green"
  else no "(CM) the renumbered merge is still red (rc=$rc)"; sed -n '1,6p' <<<"$out"; fi
else no "(CM) the renumber mutant is empty or unchanged"; fi

finish
