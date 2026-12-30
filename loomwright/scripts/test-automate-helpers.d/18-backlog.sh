# =============================================================================
# Run directly (`bash <this file>`, as run-pin-mutations.sh runs a pin), this fragment re-executes the
# suite for this one part, so its assertions run against the helpers beside it; sourced by the
# runner, BASH_SOURCE[0] is this file and $0 the runner, and the guard never fires.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 18-backlog; fi
echo "== BL. item-state / backlog / backlog-stamp (parallel-automate/18a; hermetic trees copied from fixtures/backlog-state/) =="
# The fixture (stubs, bl_* helpers, BL_WANT, T0, the BL1 board in BL_DOC) is 18-backlog-fixture.sh, this
# part's prerequisite; BL6 onward is 18b-backlog-stamp.sh.
# ---- BL1 (AC1, AC4) the board reads every fixture item in the README's state, each counted once.
bl_is "BL1 the board's per-item states equal the README table (every state has a fixture item)" \
  "$(jq -r '.items[] | "\(.item)\t\(.state)"' <<<"$BL_DOC" | env LC_ALL=C sort)" "$BL_WANT"
bl_is "BL1 every state of the closed set has at least one fixture item" \
  "$(jq -r '[.totals | to_entries[] | select(.value == 0) | .key] | join(",")' <<<"$BL_DOC")" ""
# item count, independently: the fixture's *.md files minus the five the skip list drops
BL_NFILES="$(find "$T0/.supervisor/requirements" -type f -name '*.md' | wc -l | tr -d ' ')"
bl_is "BL4 totals sum to the item count, which is the fixture's item files minus the 5 skipped (00-*, _*, README*, operator-run/, top-level -plan)" \
  "$(jq -r '"\(.totals | add) \(.item_count) \(.items | length)"' <<<"$BL_DOC")" "$((BL_NFILES - 5)) $((BL_NFILES - 5)) $((BL_NFILES - 5))"
bl_is "BL4 --json is ONE JSON object that round-trips (jq -c . | jq -e equal)" \
  "$(jq -s 'length' <<<"$BL_DOC") $([ "$(jq -S -c . <<<"$BL_DOC")" = "$(jq -c . <<<"$BL_DOC" | jq -e -S -c .)" ] && echo equal)" "1 equal"
bl_is "BL4 the totals object carries exactly the closed set, in order" \
  "$(jq -r '.totals | keys_unsorted | join(" ")' <<<"$BL_DOC")" "done abandoned parked proposed follow_up brief_shipped merged_unstamped pr_open in_flight conflict open unknown"
bl_run "$H" backlog --json --state conflict --root "$T0"
bl_is "BL4 --state conflict filters the rows; totals stay whole-tree" \
  "$(jq -r '"\([.items[].state] | unique | join(",")) \(.items | length) \(.totals | add) \(.state_filter)"' <<<"$BL_OUT")" "conflict 2 $((BL_NFILES - 5)) conflict"
bl_run "$H" backlog --state nonsense --root "$T0"
bl_is "BL4 an unknown --state exits 1 with nothing on stdout" "$BL_RC|$BL_OUT" "1|"
bl_run "$H" backlog --root "$T0"
bl_is "BL4 the table's totals line adds up and the header says github: verified" \
  "$(grep -c '^totals: .* = 24 of 24 items$' <<<"$BL_OUT") $(head -n1 <<<"$BL_OUT")" "1 backlog: 24 items — github: verified — right-size: ok"
# the requirement check trial's line: the last line of the text board only, and only while the trial is on. The tree
# gets an origin and the leg its own HOME, where the trial is switched on for that origin; no model is called.
TR="$(bl_tree tr)"; git init -q "$TR"; git -C "$TR" remote add origin https://github.com/acme/widgets.git
BL_TH="$BL/trial-home"; mkdir -p "$BL_TH"
bl_run "$H" backlog --root "$TR"; BL_TOFF="$BL_OUT"
HOME="$BL_TH" bash "$HERE/requirement-check.sh" on --root "$TR" --confirm >/dev/null 2>&1 || no "BL4 the trial could not be turned on in the fixture home"
BL_TLINE="$(HOME="$BL_TH" bash "$HERE/requirement-check.sh" line --root "$TR")"
bl_trial() { HOME="$BL_TH" bl_run "$1" backlog --root "$TR"; tail -n 1 <<<"$BL_OUT"; }
bl_is "BL4 with the trial on, the board ends with the script's own trial line" "$(bl_trial "$H")" "${BL_TLINE:-no line}"
HOME="$BL_TH" bl_run "$H" backlog --root "$TR"
bl_is "BL4 the trial line is the only change to the text board" "$(sed '$d' <<<"$BL_OUT")" "$BL_TOFF"
for g in --json --unknown "--verify-list --json"; do
  bl_run "$H" backlog $g --root "$TR"; BL_TWANT="$BL_OUT"
  HOME="$BL_TH" bl_run "$H" backlog $g --root "$TR"
  bl_is "BL4 backlog $g is the same with the trial on" "$BL_OUT" "$BL_TWANT"
done
bl_mut_check "pin: the board no longer calls the trial line" '  bash "$_BL_HERE/requirement-check.sh" line' __DELETE__ bl_trial "$BL_TLINE"
bl_use() { bl_run "$H" "$@" --root "$T0"; printf '%s|%s' "$BL_RC" "$BL_OUT"; }
bl_is "BL4 usage errors exit 1 with nothing on stdout: --unknown with --verify-list, a stray argument, an unknown flag, a missing named item, two items to item-state" \
  "$(bl_use backlog --unknown --verify-list) $(bl_use backlog bl/14-open) $(bl_use backlog --bogus) $(bl_use backlog --verify-list bl/nope) $(bl_use item-state bl/14-open bl/15-unknown)" "1| 1| 1| 1| 1|"
bl_s4() { bl_run "$1" backlog --json --root "$T0"; jq -r '"\(.totals | add)/\(.item_count)"' <<<"$BL_OUT"; }
bl_mut_check "pin AC4: one state dropped from the totals reduction" '    | ($states | split(" ")) as $S' \
  '    | ($states | split(" ") | .[1:]) as $S' bl_s4 "24/24"

# ---- BL1 (AC1) item-state's named cases: the appended stamp, no status line, a lane claim, a parked
# item named by an unfinished run (that run stale_run), a pending item with an older abandoned row.
bl_run "$H" item-state bl/01-done-appended --root "$T0"
bl_is "BL1 first-line pending + an appended done stamp ⇒ done (is_done reads ANY ## Status: line)" "$BL_RC|$BL_OUT" \
  "0|done	bl/01-done-appended	## Status: done"
bl_s1() { bl_run "$1" item-state bl/01-done-appended --root "$T0"; cut -f1 <<<"$BL_OUT"; }
bl_mut_check "pin AC1: the stamp step reads only the FIRST ## Status: line" '  if is_done "$f"; then   # the stamp step' \
  '  if case "$fs" in "## Status: done"*) true ;; *) false ;; esac; then' bl_s1 "done"
bl_run "$H" item-state bl/15-unknown --root "$T0"
bl_is "BL1 no status line ⇒ unknown with 'no status line'" "$BL_OUT" "unknown	bl/15-unknown	no status line"
bl_run "$H" item-state bl/16-off-enum --root "$T0"
bl_is "BL1 an off-enum status ⇒ unknown naming the offending line" "$BL_OUT" "unknown	bl/16-off-enum	off-enum status line: ## Status: in review — PR #9"
bl_run "$H" item-state bl/10-lane --root "$T0"
bl_is "BL1 an item named by a live lane in lane-status --json ⇒ in_flight with the lane name" "$BL_OUT" "in_flight	bl/10-lane	lane L2 (running) from lane-status"
bl_run "$H" item-state bl/14-open --root "$T0"
bl_is "BL1 a removed lane's item is no claim ⇒ the item's own ready status reads open" "$BL_OUT" "open	bl/14-open	## Status: ready"
bl_run "$H" item-state bl/03-parked --root "$T0"
bl_is "BL1 a parked item named by an unfinished run's ## Current ⇒ parked, and that run stale_run" "$BL_OUT" \
  "parked	bl/03-parked	## Status: parked
stale_run	.supervisor/automate/automate-2026-10-10-100000.md	its ## Current item bl/03-parked reads parked"
bl_run "$H" item-state bl/17-in-flight --root "$T0"
bl_is "BL1 an unfinished run's ## Current with no PR ⇒ in_flight naming the run" "$BL_OUT" \
  "in_flight	bl/17-in-flight	## Current of unfinished run .supervisor/automate/automate-2026-10-12-100000.md"
bl_run "$H" item-state bl/09-pr-open --json --root "$T0"
bl_is "BL1 a claim whose PR is in the OPEN list ⇒ pr_open with the PR" "$(jq -r '"\(.state) \(.pr) \(.pr_state)"' <<<"$BL_OUT")" \
  "pr_open https://github.com/acme/widgets/pull/109 open"
bl_run "$H" item-state bl/11-conflict --json --root "$T0"
bl_is "BL1 a pending item with an older run's # abandoned: row ⇒ conflict, both sources with their dates" \
  "$(jq -r '"\(.state)|\(.conflict.run_file)|\(.conflict.run_date)|\(.conflict.row)|\(.conflict.item_stamp_date)"' <<<"$BL_OUT")" \
  "conflict|.supervisor/automate/automate-2026-09-01-100000.md|2026-09-01|- [x] .supervisor/requirements/bl/11-conflict.md  # abandoned: owner dropped it|undated"
bl_is "BL1 the conflict evidence line names the row's run file, its run date and the item's own status" \
  "$(jq -r '.evidence' <<<"$BL_OUT")" \
  "- [x] .supervisor/requirements/bl/11-conflict.md  # abandoned: owner dropped it in .supervisor/automate/automate-2026-09-01-100000.md (run automate-2026-09-01-100000, 2026-09-01) vs the item's own ## Status: pending (last dated stamp: undated)"
bl_run "$H" item-state no/such-item --root "$T0"
bl_is "BL1 an item that does not exist exits 1 with nothing on stdout" "$BL_RC|$BL_OUT" "1|"

# ---- BL2 (AC2) a pending item checked `- [x]` in a run file ⇒ merged_unstamped naming the line.
bl_s2() { bl_run "$1" backlog --root "$T0"; grep -F '06-merged-unstamped' <<<"$BL_OUT" | cut -f2,6; }
bl_is "BL2 a plain - [x] row ⇒ merged_unstamped (never open), naming the run-file line" "$(bl_s2 "$H")" \
  "merged_unstamped	— run file .supervisor/automate/automate-2026-09-01-100000.md: - [x] .supervisor/requirements/bl/06-merged-unstamped.md"
bl_mut_check "pin AC2: the plain check-off evidence lookup deleted" '  if [ -n "$P_X" ]; then BL_S=merged_unstamped' __DELETE__ \
  bl_s2 "merged_unstamped	— run file .supervisor/automate/automate-2026-09-01-100000.md: - [x] .supervisor/requirements/bl/06-merged-unstamped.md"
bl_is "BL2 a fleet closeout line and a slug-named merged PR are merge evidence too" \
  "$(jq -r '.items[] | select(.item == "bl/08-fleet" or .item == "bl/07-merged-pr") | "\(.state) \(.pr)"' <<<"$BL_DOC")" \
  "merged_unstamped https://github.com/acme/widgets/pull/107
merged_unstamped https://github.com/acme/widgets/pull/108"
bl_is "BL2 the slug-named PR's evidence names the key and where it matched" \
  "$(jq -r '.items[] | select(.item == "bl/07-merged-pr") | .evidence' <<<"$BL_DOC")" "merged PR #107 names 07-merged-pr (head feature/bl-07-merged-pr)"
# A false PR match would hide steps 3-5, so a merged PR is evidence only on a whole-token,
# distinctive key: decoy #901's title contains the id-less basename `spec`, decoy #902's head
# `feature/x11-conflict` and title `fix: x11-conflict cleanup` hold `11-conflict` with no boundary,
# decoy #950's title names the longer sibling slug `11-conflict-guard`, and decoys #951 (title) /
# #952 (head) name the longer sibling folder's `sub-bl/spec`.
bl_s2b() { bl_run "$1" backlog --json --root "$T0"; jq -r '[.items[] | select(.item == "bl/spec" or .item == "bl/11-conflict") | "\(.item)=\(.state)"] | join(" ")' <<<"$BL_OUT"; }
bl_is "BL2 a title merely containing an id-less basename, a head ending with the slug at no boundary, and a longer sibling slug or folder in a title or head, are no merge evidence (the conflict stays visible)" \
  "$(bl_s2b "$H")" "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: the head match loses its / or - boundary (x11-conflict masks the conflict)" '    return (c == "/" || (c == "-" && !fq))' '    return 1' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: a folder-qualified head key admits a - before it (feature/sub-bl/spec names bl/spec)" '    return (c == "/" || (c == "-" && !fq))' '    return (c == "/" || c == "-")' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: an id-less slug counts as a distinctive key (spec matches the decoy title)" '    K1 = (slug ~ /^[0-9]+[a-z]?-./) ? slug : ""' '    K1 = slug' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: the title match loses its token boundary" '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9_\/-]/) return 1' '      return 1' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: the title match admits _/- after the key (11-conflict-guard masks the conflict)" '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9_\/-]/) return 1' '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9\/]/) return 1' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: a folder-qualified title key admits _/- before it (sub-bl/spec names bl/spec)" '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9_\/-]/) return 1' '      if (b !~ /[A-Za-z0-9]/ && a !~ /[A-Za-z0-9_\/-]/) return 1' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_mut_check "pin: a title key admits / after it (bl/spec/notes names bl/spec, 11-conflict/notes masks the conflict)" '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9_\/-]/) return 1' '      if (b !~ /[A-Za-z0-9]/ && !(fq && b ~ /[_-]/) && a !~ /[A-Za-z0-9_-]/) return 1' bl_s2b "bl/11-conflict=conflict bl/spec=open"
bl_run "$H" backlog --verify-list bl/spec --root "$T0"
bl_is "BL2 the decoy is still offered as a --verify-list candidate (a candidate, never evidence)" \
  "$(grep -c '^  candidate: #901 https://github.com/acme/widgets/pull/901 — feat(verify): spec replay$' <<<"$BL_OUT")" "1"
# the folder-qualified key IS evidence for an id-less item: a PR whose title names `bl/spec`
mkdir -p "$BL/fixq/gh"; cp "$BL_FIX/lane-status.json" "$BL/fixq/"; cp "$BL_FIX/gh/open.json" "$BL/fixq/gh/"
printf '[{"number":903,"url":"https://github.com/acme/widgets/pull/903","title":"feat: ship bl/spec","headRefName":"feature/ship"}]' > "$BL/fixq/gh/merged.json"
BL_FIXDIR_OVR="$BL/fixq" bl_run "$H" item-state bl/spec --json --root "$T0"
bl_is "BL2 the folder-qualified key (bl/spec as a whole token in a title) is merge evidence for an id-less item" \
  "$(jq -r '"\(.state) \(.pr) \(.evidence)"' <<<"$BL_OUT")" "merged_unstamped https://github.com/acme/widgets/pull/903 merged PR #903 names bl/spec (title)"
# A key two items share names neither: fixtures/backlog-state/collision/ adds pk/05-shared + qq/05-shared
# (one id-prefixed slug, two folders) and x/bl/spec (folder-qualified key bl/spec, like bl/spec). One
# merged PR per case: a pk-qualified head or title is pk's evidence and never qq's, a bare 05-shared
# title is neither's, and with x/bl/spec present a title naming bl/spec is no item's.
TC="$(bl_tree tc)"; cp -R "$BL_FIX/collision/." "$TC/.supervisor/requirements/"
bl_coll() { # <helper> — `<case>:<bl/spec>/<pk>/<qq>` (board order) per merged-PR case
  local c t h
  for c in 'head|feature/pk-05-shared|chore' 'slash|feature/pk/05-shared|chore' 'title|feature/x|feat: pk/05-shared done' 'bare|feature/x|fix: 05-shared' 'spec|feature/x|feat: ship bl/spec'; do
    h="${c#*|}"; t="${h#*|}"; h="${h%%|*}"
    jq -n -c --arg h "$h" --arg t "$t" '[{number: 960, url: "https://github.com/acme/widgets/pull/960", title: $t, headRefName: $h}]' > "$BL/fixq/gh/merged.json"
    BL_FIXDIR_OVR="$BL/fixq" bl_run "$1" backlog --json --root "$TC"
    printf '%s:%s ' "${c%%|*}" "$(jq -r '[.items[] | select(.item == "pk/05-shared" or .item == "qq/05-shared" or .item == "bl/spec") | .state] | join("/")' <<<"$BL_OUT")"
  done
}
BL_COLL_WANT="head:open/merged_unstamped/open slash:open/merged_unstamped/open title:open/merged_unstamped/open bare:open/open/open spec:open/open/open "
bl_is "BL2 a key two items share is no evidence: a pk/05-shared head or title is pk's alone, a bare 05-shared or (with x/bl/spec) bl/spec title names no item" \
  "$(bl_coll "$H")" "$BL_COLL_WANT"
bl_mut_check "pin: a key another item shares stays a key (the pk/05-shared PR is qq/05-shared's evidence too)" \
  '  function own(k, f) { return (k == "" || (k in KS) || ((k in KO) && KO[k] != f)) ? "" : k }' '  function own(k, f) { return k }' bl_coll "$BL_COLL_WANT"
# Product Owner names items `{YYYY-MM-DD-HHMMSS}-{slug}.md`: fixtures/backlog-state/stamped/ adds four
# (README there). Keys come from the name with the stamp removed; a short id (`29a`) is a --verify-list
# candidate only (whole token, head or title, unique across the item set), never evidence.
TS="$(bl_tree ts)"; cp -R "$BL_FIX/stamped/ts" "$BL_FIX/stamped/tt" "$TS/.supervisor/requirements/"
mkdir -p "$BL/fixs/gh"; cp "$BL_FIX/lane-status.json" "$BL/fixs/"; cp "$BL_FIX/gh/open.json" "$BL/fixs/gh/"; cp "$BL_FIX/stamped/gh/merged.json" "$BL/fixs/gh/"
bl_ts() { # <helper> — `<short>=<state>/<candidate numbers>` for the four stamped items
  BL_FIXDIR_OVR="$BL/fixs" bl_run "$1" backlog --json --root "$TS"
  jq -r '[.items[] | select(.folder == "ts" or .folder == "tt") | "\(.item | split("/") | last | .[18:21])=\(.state)/\([.candidates[].number] | map(tostring) | join(","))"] | join(" ")' <<<"$BL_OUT"
}
BL_TS_WANT="28g=merged_unstamped/970 29a=open/971 30b=open/ 30b=open/"
bl_is "BL2 a stamped item: a head carrying the de-stamped slug is evidence; a short id alone is a candidate, never evidence; a shared short id and a non-token 129a / 29ax are no candidate" \
  "$(bl_ts "$H")" "$BL_TS_WANT"
BL_FIXDIR_OVR="$BL/fixs" bl_run "$H" item-state ts/2026-12-03-170000-28g-claim-holder --root "$TS"
bl_is "BL2 the stamped item's evidence names the de-stamped key" "$(cut -f1,3 <<<"$BL_OUT")" \
  "merged_unstamped	merged PR #970 names 28g-claim-holder (head fix/28g-claim-holder)"
BL_FIXDIR_OVR="$BL/fixs" bl_run "$H" backlog --verify-list ts/2026-12-03-180000-29a-kernel-reader --root "$TS"
bl_is "BL2 --verify-list offers the short-id PR as the stamped item's candidate" \
  "$(grep -A1 -F 'verify	ts/2026-12-03-180000-29a-kernel-reader	open' <<<"$BL_OUT" | sed -n 2p)" \
  "  candidate: #971 https://github.com/acme/widgets/pull/971 — fix(kernel): read the stamp - 29a"
bl_mut_check "pin: the stamp is not removed before the keys are read (no key, no candidate)" '   # de-stamp' __DELETE__ bl_ts "$BL_TS_WANT"
bl_mut_check "pin: a short id alone counts as merge evidence (29a reads merged_unstamped)" \
  '          else if (tok(MT[i], k3, 1)) mk = k3 " (title)"' '          else if (tok(MT[i], k3, 1) || idtok(ML[i], ki)) mk = k3 " (title)"' bl_ts "$BL_TS_WANT"
bl_mut_check "pin: the short-id candidate match dropped (29a has no candidate)" \
  '        if (nc < 3 && ((lk != "" && index(ML[i], lk)) || idtok(ML[i], ki))) {' '        if (nc < 3 && lk != "" && index(ML[i], lk)) {' bl_ts "$BL_TS_WANT"
bl_mut_check "pin: a short id two items share still yields a candidate (30b gets #972)" \
  '      ki = (KI == "") ? "" : tolower(substr(own("\001" KI, f), 2))' '      ki = tolower(KI)' bl_ts "$BL_TS_WANT"
bl_mut_check "pin: the short-id match loses its token boundary (129a / 29ax name 29a)" \
  '      if (b !~ /[A-Za-z0-9]/ && a !~ /[A-Za-z0-9]/) return 1' '      return 1' bl_ts "$BL_TS_WANT"

# ---- BL3 (AC3) parked (merged … into `X` as Part B — …) with X done ⇒ done, naming X; a cycle ⇒ unknown.
bl_s3() { bl_run "$1" item-state pk/01-merged-into --json --root "$T0"; jq -r '"\(.state) \(.via)"' <<<"$BL_OUT"; }
bl_is "BL3 an item parked into a done X reads done and names X" "$(bl_s3 "$H")" "done pk/02-target"
bl_mut_check "pin AC3: the follow-into-X line deleted (the item reads parked)" "        case \"\$x\" in '\`'*)" __DELETE__ bl_s3 "done pk/02-target"
bl_run "$H" item-state pk/03-cycle-a --root "$T0"
bl_is "BL3 a parked chain that comes back to itself ⇒ unknown (parked chain cycle)" "$(cut -f1 <<<"$BL_OUT") $(grep -c 'parked chain cycle' <<<"$BL_OUT")" "unknown 1"

# ---- BL5 (AC5) gh failing ⇒ every PR field unverified, header github: unverified, no pr_open, and a
# claim stays in_flight (never open).
bl_s5() {
  BL_GH_FAIL=1 bl_run "$1" backlog --json --root "$T0"
  jq -r '"\(.github) \([.items[] | select(.pr_state != "unverified")] | length) \(.totals.pr_open) \(.items[] | select(.item == "bl/09-pr-open") | .state)"' <<<"$BL_OUT"
}
bl_is "BL5 gh failing ⇒ github unverified, 0 items with a verified PR field, 0 pr_open, the claimed item in_flight" "$(bl_s5 "$H")" "unverified 0 0 in_flight"
BL_GH_FAIL=1 bl_run "$H" backlog --root "$T0"
bl_is "BL5 the table header says github: unverified" "$(head -n1 <<<"$BL_OUT")" "backlog: 24 items — github: unverified — right-size: ok"
BL_UNV="$BL_OUT"
BL_GH_FAIL=1 bl_run "$H" backlog --json --root "$T0"
bl_s5b() {
  BL_GH_FAIL=1 bl_run "$1" backlog --json --root "$T0"
  jq -r '"\(.totals.open) \([.items[] | select(.state == "unknown" and (.evidence | endswith("(merged-PR lookup unverified)")) and (.evidence | startswith("## Status: pending") or startswith("## Status: ready"))) | .item] | sort | join(","))"' <<<"$BL_OUT"
}
bl_is "BL5 no item reads open under the failure: every pending/ready item with no other evidence (07's only evidence is a PR) reads unknown, naming the unverified lookup" \
  "$(bl_s5b "$H")" "0 bl/07-merged-pr,bl/12-kept-open,bl/14-open,bl/spec"
bl_mut_check "pin AC5: a pending item reads open although the merged-PR lookup failed" '    if [ "$_BL_GH" = verified ]; then BL_S=open; else BL_S=unknown; fi' '    BL_S=open' bl_s5b "0 bl/07-merged-pr,bl/12-kept-open,bl/14-open,bl/spec"
BL_GH_FAIL=1 bl_run "$H" backlog --verify-list bl/14-open --root "$T0"
bl_is "BL5 --verify-list under the failure says its candidates are unverified, never 'none'" \
  "$(grep -c '^  candidate: none' <<<"$BL_OUT") $([ "$(grep -c '^  candidate: unverified ' <<<"$BL_OUT")" = "$(grep -c '^verify	' <<<"$BL_OUT")" ] && echo all-unverified)" "0 all-unverified"
BL_GH_FAIL=1 bl_run "$H" backlog --unknown --root "$T0"
bl_is "BL5 --unknown under the failure tells a pending item to re-run with gh, not to add a status line" \
  "$(grep -F 'bl/14-open' <<<"$BL_OUT" | grep -c 'fix: re-run when gh can read the merged-PR list')" "1"
bl_mut_check "pin AC5: a failed gh pr list read as a verified empty list" '  _BL_GH=unverified' '  _BL_GH=verified' bl_s5 "unverified 0 0 in_flight"
bl_is "BL5 exactly two gh reads per pass (merged + open), both pr list" \
  "$(: > "$BL/gh.log"; bl_run "$H" backlog --root "$T0"; grep -c '^pr list --state merged ' "$BL/gh.log") $(grep -c '^pr list --state open ' "$BL/gh.log") $(grep -c . "$BL/gh.log")" "1 1 2"
