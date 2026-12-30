# =============================================================================
# 18b-backlog-stamp — BL6 to BL18 of the backlog legs, moved verbatim out of 18-backlog.sh (2026-12-11) so the
# two halves run in separate pool groups. Prerequisite: 18-backlog-fixture (TAH_PREREQ).
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exec bash "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/test-automate-helpers.sh" 18b-backlog-stamp; fi
echo "== BL (cont.). kept-open, right-size column, --unknown, backlog-stamp, readers never write, --offline, follow-ups, locks, fences =="
# ---- BL6 (AC1, AC6) Kept open: a marker dated ON the abandoning run's date settles it (open); a later
# run's row raises the conflict again.
bl_s6() { bl_run "$1" item-state bl/12-kept-open --root "$T0"; cut -f1 <<<"$BL_OUT"; }
bl_is "BL6 a Kept-open marker dated on the run's own date ⇒ the item reads its own status (open)" "$(bl_s6 "$H")" "open"
bl_mut_check "pin AC6: the run-date comparison <= flipped to <" '      if [ "$rdn" -le "$kd" ]; then continue; fi' \
  '      if [ "$rdn" -lt "$kd" ]; then continue; fi' bl_s6 "open"
bl_mut_check "pin AC6: the Kept-open lookup deleted" '    if [ -n "$d" ] && [ "${d//-/}" -gt "$kd" ]; then kd="${d//-/}"; fi' __DELETE__ bl_s6 "open"
bl_run "$H" item-state bl/13-kept-reraised --root "$T0"
bl_is "BL6 the same marker, then a LATER run's # skipped: row ⇒ conflict again (naming the later run)" \
  "$(cut -f1 <<<"$BL_OUT") $(grep -c 'automate-2026-10-01-100000, 2026-10-01' <<<"$BL_OUT")" "conflict 1"
T6="$(bl_tree t6)"
printf '# Automate Run: a later run\n## Status: done\n## Queue\n- [x] .supervisor/requirements/bl/12-kept-open.md  # abandoned: dropped again\n## Current\n- item: null\n## Progress\n' \
  > "$T6/.supervisor/automate/automate-2026-09-20-100000.md"
bl_run "$H" item-state bl/12-kept-open --root "$T6"
bl_is "BL6 a later run's # abandoned: row for the kept-open item ⇒ conflict again" "$(cut -f1 <<<"$BL_OUT") $(grep -c '2026-09-20' <<<"$BL_OUT")" "conflict 1"

# ---- BL7 (AC8) the right-size column: ONE call over the whole item list; a failure ⇒ unknown there only.
: > "$BL/rs.log"
LOOMWRIGHT_RIGHT_SIZE_BIN="$BL/bin/rsize" bl_run "$H" backlog --json --root "$T0"
bl_is "BL7 right-size is called once, over all 24 items, and its verdict fills the column" \
  "$(grep -c '^call ' "$BL/rs.log") $(awk '/^call /{ print $2, $3 }' "$BL/rs.log") $(jq -r '[.items[] | select(.right_size == "ok")] | length' <<<"$BL_OUT")" "1 24 --json 24"
bl_is "BL7 the states are the same with the right-size column on" \
  "$(jq -r '.items[] | "\(.item)\t\(.state)"' <<<"$BL_OUT" | env LC_ALL=C sort)" "$BL_WANT"
BL_RS_FAIL=1 LOOMWRIGHT_RIGHT_SIZE_BIN="$BL/bin/rsize" bl_run "$H" backlog --json --root "$T0"
bl_is "BL7 a right-size failure ⇒ every right_size unknown, the header field unknown, the states unchanged" \
  "$(jq -r '"\([.items[] | select(.right_size != "unknown")] | length) \(.right_size)"' <<<"$BL_OUT") $([ "$(jq -r '.items[] | "\(.item)\t\(.state)"' <<<"$BL_OUT" | env LC_ALL=C sort)" = "$BL_WANT" ] && echo same)" "0 unknown same"
bl_run "$H" backlog --json --root "$T0"
bl_is "BL7 the real right-size (no stub): the one item with a Touches section reads small, a Touches-less one unknown" \
  "$(jq -r '[.items[] | select(.item == "bl/14-open" or .item == "bl/15-unknown") | .right_size] | join(" ")' <<<"$BL_OUT")" "small unknown"

# ---- BL8 (AC9) --unknown and --verify-list list, suggest and write nothing.
BL_BEFORE="$(bl_sum "$T0")"
bl_run "$H" backlog --unknown --root "$T0"
bl_is "BL8 --unknown lists every unknown and brief_shipped item, each with a suggested fix" \
  "$(cut -f1,2 <<<"$BL_OUT" | env LC_ALL=C sort | tr '\n' ' ') $(grep -c '	fix: ' <<<"$BL_OUT")" \
  "bl/05-brief-shipped	brief_shipped bl/15-unknown	unknown bl/16-off-enum	unknown pk/03-cycle-a	unknown pk/04-cycle-b	unknown  5"
bl_is "BL8 the brief_shipped fix names its candidate merged PR; an unknown one offers status / stamp / abandon" \
  "$(grep -c 'bl/05-brief-shipped.*candidate #105 ' <<<"$BL_OUT") $(grep -c 'bl/15-unknown.*add ## Status: pending, stamp done with the PR that shipped it, or mark abandoned' <<<"$BL_OUT")" "1 1"
bl_run "$H" backlog --verify-list bl/14-open --root "$T0"
bl_is "BL8 --verify-list lists brief_shipped, unknown and conflict items plus the named one" \
  "$(awk -F '\t' '$1 == "verify" { print $2 }' <<<"$BL_OUT" | env LC_ALL=C sort | tr '\n' ' ')" \
  "bl/05-brief-shipped bl/11-conflict bl/13-kept-reraised bl/14-open bl/15-unknown bl/16-off-enum pk/03-cycle-a pk/04-cycle-b "
bl_is "BL8 --verify-list shows candidate merged PRs from the cached list" \
  "$(grep -c '^  candidate: #105 https://github.com/acme/widgets/pull/105 — docs: brief-shipped work$' <<<"$BL_OUT")" "1"
bl_is "BL8 --unknown and --verify-list wrote nothing" "$(bl_sum "$T0")" "$BL_BEFORE"

# ---- BL9 (AC10) backlog-stamp: nothing without --confirm; the engine shape with it; every refusal
# exit 1 with nothing written.
T9="$(bl_tree t9)"; BL_B9="$(bl_sum "$T9")"
bl_s9() { bl_run "$1" backlog-stamp bl/14-open done --pr https://github.com/acme/widgets/pull/114 --root "$T9"; printf '%s %s' "$BL_RC" "$([ "$(bl_sum "$T9")" = "$BL_B9" ] && echo unchanged || echo written)"; }
bl_is "BL9 backlog-stamp without --confirm exits 1 and writes nothing" "$(bl_s9 "$H")" "1 unchanged"
bl_mut_check "pin AC10: the --confirm guard deleted" '  [ "$confirm" = 1 ] || {' __DELETE__ bl_s9 "1 unchanged"
rm -rf "$T9"; T9="$(bl_tree t9)"; BL_B9="$(bl_sum "$T9")"
bl_refuse() { # <label> <args...> — exit 1, stdout empty, the tree byte-unchanged
  local l="$1"; shift
  bl_run "$H" backlog-stamp "$@" --root "$T9" --confirm
  bl_is "BL9 refused: $l (exit 1, nothing written)" "$BL_RC $([ "$(bl_sum "$T9")" = "$BL_B9" ] && echo unchanged)" "1 unchanged"
}
bl_refuse "an already-done item" bl/01-done-appended done --pr https://github.com/acme/widgets/pull/1
bl_refuse "a path outside the requirements tree" .supervisor/automate/automate-2026-09-01-100000.md done --pr https://github.com/acme/widgets/pull/1
bl_refuse "an absolute home path in an argument" bl/14-open abandoned --reason "see /Users/alice/notes"
bl_refuse "an absolute home path as the item" /home/alice/proj/.supervisor/requirements/bl/14-open.md abandoned --reason gone
bl_refuse "done without a --pr" bl/14-open done
bl_refuse "an unknown stamp" bl/14-open finished --pr https://github.com/acme/widgets/pull/1
bl_refuse "kept-open without --supersedes" bl/11-conflict kept-open
bl_refuse "done_with_escalation without --owed" bl/14-open done_with_escalation --pr https://github.com/acme/widgets/pull/1
bl_refuse "abandoned without --reason" bl/14-open abandoned
bl_refuse "a flag another stamp owns (done with --reason)" bl/14-open done --pr https://github.com/acme/widgets/pull/1 --reason x
bl_refuse "a --pr that is not an https url" bl/14-open done --pr widgets#1
bl_refuse "a --date that is not YYYY-MM-DD" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2026/09/01
bl_refuse "a --supersedes that is not a run_id" bl/11-conflict kept-open --supersedes 'a b'
bl_refuse "a --pr carrying an embedded newline and a heading" bl/14-open done --pr "https://github.com/acme/widgets/pull/1
## Status: done"
bl_refuse "a --pr with a space" bl/14-open done --pr "https://github.com/acme/widgets/pull/1 extra"
bl_refuse "a --pr that is not a /pull/<n> url" bl/14-open done --pr https://github.com/acme/widgets
bl_refuse "a kept-open --date later than today (it would settle future runs' rows)" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2099-01-01
bl_refuse "a --date with an impossible month" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2026-13-01
bl_refuse "a --date with no value" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date
bl_refuse "a --date that is no calendar day (February 31)" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2026-02-31
bl_refuse "a --date that is no calendar day (April 31)" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2026-04-31
bl_refuse "a --date of February 29 outside a leap year" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2025-02-29
bl_refuse "a --date of February 29 in a century non-leap year" bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 1900-02-29
bl_refuse "a control character in --reason" bl/14-open abandoned --reason "$(printf 'gone\033[2J')"
bl_refuse "a multi-line --owed" bl/14-open done_with_escalation --pr https://github.com/acme/widgets/pull/1 --owed "$(printf 'a\n## Status: done')"
bl_s9d() { bl_run "$1" backlog-stamp bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2099-01-01 --root "$T9" --confirm; printf '%s %s' "$BL_RC" "$([ "$(bl_sum "$T9")" = "$BL_B9" ] && echo unchanged || echo written)"; }
bl_mut_check "pin: the future --date refusal deleted" '      [ "$((10#${date//-/}))" -le "$((10#${today//-/}))" ]' '      : ;;' bl_s9d "1 unchanged"
rm -rf "$T9"; T9="$(bl_tree t9)"; BL_B9="$(bl_sum "$T9")"
ln -s "$T9/.supervisor/requirements/bl/14-open.md" "$T9/.supervisor/requirements/bl/18-link.md"; BL_B9="$(bl_sum "$T9")"
bl_refuse "a symlinked item" bl/18-link abandoned --reason gone
rm -f "$T9/.supervisor/requirements/bl/18-link.md"; BL_B9="$(bl_sum "$T9")"
bl_run "$H" backlog-stamp bl/14-open done --pr https://github.com/acme/widgets/pull/114 --pr https://github.com/acme/widgets/pull/115 --root "$T9" --confirm
bl_is "BL9 done --confirm appends closeout's line set: sentinel, ## Status: done, Completed, the done/ brief, one PR line per --pr" \
  "$BL_RC|$(tail -n 8 "$T9/.supervisor/requirements/bl/14-open.md" | sed -E 's/^(- \*\*Completed:\*\* )[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$/\1<ts>/')" \
  "0|
<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** <ts>
- **Brief:** .supervisor/jobs/done/2026-09-20-bl-14-open.md
- **PR:** https://github.com/acme/widgets/pull/114
- **PR:** https://github.com/acme/widgets/pull/115
- **Requirement version:** $(bash "$H" requirement-version "$T9/.supervisor/requirements/bl/14-open.md")"
bl_run "$H" item-state bl/14-open --root "$T9"
bl_is "BL9 the stamped item now reads done" "$(cut -f1 <<<"$BL_OUT")" "done"
bl_run "$H" backlog-stamp bl/17-in-flight done_with_escalation --pr https://github.com/acme/widgets/pull/117 --owed "the docs pass" --root "$T9" --confirm
bl_is "BL9 done_with_escalation: the same lines under its own heading, Brief unknown when no done/ brief, plus Owed" \
  "$BL_RC|$(tail -n 7 "$T9/.supervisor/requirements/bl/17-in-flight.md" | sed -E 's/^(- \*\*Completed:\*\* ).*$/\1<ts>/')" \
  "0|<!-- loomwright:requirement-closeout -->
## Status: done_with_escalation
- **Completed:** <ts>
- **Brief:** unknown
- **PR:** https://github.com/acme/widgets/pull/117
- **Requirement version:** $(bash "$H" requirement-version "$T9/.supervisor/requirements/bl/17-in-flight.md")
- **Owed:** the docs pass"
bl_run "$H" backlog-stamp bl/16-off-enum abandoned --reason "superseded by bl/14-open" --root "$T9" --confirm
bl_is "BL9 abandoned: ## Status: done_with_escalation — ABANDONED (<reason>), and the item reads abandoned" \
  "$BL_RC|$(tail -n 1 "$T9/.supervisor/requirements/bl/16-off-enum.md")|$(bl_run "$H" item-state bl/16-off-enum --root "$T9"; cut -f1 <<<"$BL_OUT")" \
  "0|## Status: done_with_escalation — ABANDONED (superseded by bl/14-open)|abandoned"
bl_run "$H" backlog-stamp bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2026-09-01 --root "$T9" --confirm
bl_is "BL9 kept-open writes the D-conflict-1 marker, which settles the conflict" \
  "$BL_RC|$(tail -n 1 "$T9/.supervisor/requirements/bl/11-conflict.md")|$(bl_run "$H" item-state bl/11-conflict --root "$T9"; cut -f1 <<<"$BL_OUT")" \
  "0|- **Kept open:** 2026-09-01 — supersedes automate-2026-09-01-100000|open"
for bl_i in 1 2 3 4; do
  BL_FIXDIR="$BL_FIX" bash "$H" backlog-stamp bl/12-kept-open kept-open --supersedes "automate-2026-10-2${bl_i}-100000" --root "$T9" --confirm >/dev/null 2>&1 &
done
wait
bl_is "BL9 four concurrent stamps on one item keep all four lines and leave no lock behind (one writer at a time)" \
  "$(grep -c '^- \*\*Kept open:\*\* ' "$T9/.supervisor/requirements/bl/12-kept-open.md") $(find "$T9/.supervisor" -name '*.lock' | wc -l | tr -d ' ')" "5 0"
# The lock must not rest on the `mkdir` command: uutils mkdir (ubuntu-latest's default) can exit 0 for
# two racers, and two holders lose a line, which is how the leg above flaked with `4 0`. The shim exits
# 0 whenever the directory exists, so that behaviour is present every time, on every platform.
mkdir -p "$T9/false-win-bin"
printf '#!/bin/sh\n"%s" "$@" 2>/dev/null && exit 0\nfor a in "$@"; do l="$a"; done\n[ -d "$l" ] && exit 0\nexit 1\n' "$(command -v mkdir)" > "$T9/false-win-bin/mkdir"
chmod +x "$T9/false-win-bin/mkdir"
for bl_i in 5 6 7 8; do
  PATH="$T9/false-win-bin:$PATH" BL_FIXDIR="$BL_FIX" bash "$H" backlog-stamp bl/12-kept-open kept-open --supersedes "automate-2026-10-2${bl_i}-100000" --root "$T9" --confirm >/dev/null 2>&1 &
done
wait
bl_is "BL9 a mkdir that lets racers win changes nothing: four more concurrent stamps keep all four lines" \
  "$(grep -c '^- \*\*Kept open:\*\* ' "$T9/.supervisor/requirements/bl/12-kept-open.md") $(find "$T9/.supervisor" -name '*.lock' | wc -l | tr -d ' ')" "9 0"
bl_is "BL9 no stamp wrote an absolute home path" "$(grep -rlE '/(Users|home)/' "$T9/.supervisor/requirements" | wc -l | tr -d ' ')" "0"
# The home-path scan covers every written / item-naming value but NOT the --root locator: an absolute
# checkout under /Users or /home is the normal case. `hr+/home/alice/proj` is home-shaped (the `+`
# before /home is a non-word char, so the scan's regex matches it), unlike a mktemp root.
TH="$(bl_tree 'hr+/home/alice/proj')"
bl_is "BL9 the home-shaped fixture root really matches the scan's regex" \
  "$(printf '%s\n' "$TH" | grep -cE '(^|[^A-Za-z0-9._-])/(Users|home)/[^/]')" "1"
bl_run "$H" backlog-stamp bl/14-open done --pr https://github.com/acme/widgets/pull/114 --root "$TH" --confirm
bl_is "BL9 an explicit --root under a home-shaped path stamps (exit 0, the item reads done, no home path written)" \
  "$BL_RC|$(bl_run "$H" item-state bl/14-open --root "$TH"; cut -f1 <<<"$BL_OUT")|$(grep -rlE '/(Users|home)/' "$TH/.supervisor/requirements" | wc -l | tr -d ' ')" "0|done|0"
BL_BH="$(bl_sum "$TH")"
bl_run "$H" backlog-stamp bl/16-off-enum abandoned --reason "see /Users/alice/notes" --root "$TH" --confirm
bl_is "BL9 refused: a home path in --reason even when --root is home-shaped (exit 1, nothing written)" \
  "$BL_RC $([ "$(bl_sum "$TH")" = "$BL_BH" ] && echo unchanged)|$BL_ERR" "1 unchanged|backlog-stamp: refused — an absolute home path in an argument (nothing written)"
bl_sh1() { bl_run "$1" backlog-stamp bl/16-off-enum abandoned --reason gone --root "$TH"; head -n 1 <<<"$BL_OUT"; }
bl_mut_check "pin: the home-path scan also reads --root (an absolute home checkout is refused)" \
  "  a=\"\$(printf '%s\n' \"\$given\" \"\$mode\" \"\$prs\"" "  a=\"\$(printf '%s\n' \"\$root\" \"\$given\" \"\$mode\" \"\$prs\" \"\$owed\" \"\$reason\" \"\$sup\" \"\$date\")\"" \
  bl_sh1 "backlog-stamp: would append to .supervisor/requirements/bl/16-off-enum.md:"
bl_sh2() { bl_run "$1" backlog-stamp bl/16-off-enum abandoned --reason "see /Users/alice/notes" --root "$TH"; printf '%s|%s' "$BL_RC" "$BL_OUT"; }
bl_mut_check "pin: the home-path scan disabled (a home path in --reason is written)" \
  "  a=\"\$(printf '%s\n' \"\$given\" \"\$mode\" \"\$prs\"" "  a=''" bl_sh2 "1|"

# ---- BL10 the readers never write: a full board + every item-state over the tree leaves it byte-unchanged.
BL_B10="$(bl_sum "$T0")"
bl_run "$H" backlog --root "$T0"; bl_run "$H" backlog --json --root "$T0"; bl_run "$H" item-state bl/03-parked --root "$T0"
bl_is "BL10 item-state and backlog wrote nothing under the tree" "$(bl_sum "$T0")" "$BL_B10"
bl_is "BL10 no printed row carries an absolute path" "$(grep -c "$BL" <<<"$BL_DOC")" "0"

# ---- BL11 lanes.tsv gets the same separator scrub as merged.tsv / open.tsv: a lane-status field
# carrying a raw \037 (the prep awk's own field separator) reads as a space, never a field split.
mkdir -p "$BL/fixus/gh"; cp "$BL_FIX/gh/merged.json" "$BL_FIX/gh/open.json" "$BL/fixus/gh/"
jq '(.lanes[] | select(.item | test("bl/10-lane")) | .state) |= "run\u001fning"' "$BL_FIX/lane-status.json" > "$BL/fixus/lane-status.json"
bl_us() { BL_FIXDIR_OVR="$BL/fixus" bl_run "$1" item-state bl/10-lane --root "$T0"; printf '%s' "$BL_OUT"; }
bl_is "BL11 a \\037 in a lane-status field is scrubbed to a space (the lane claim still reads whole)" \
  "$(bl_us "$H")" "in_flight	bl/10-lane	lane L2 (run ning) from lane-status"
bl_mut_check "lanes.tsv scrub removed" '  "$JQ" -r '"'"'def scrub: tostring | gsub(' '  "$JQ" -r '"'"'def scrub: tostring;' bl_us "in_flight	bl/10-lane	lane L2 (run ning) from lane-status"

# ---- BL12 (pa25 AC1) backlog --offline: no gh call and no right-size call in any mode; the document
# is the gh-failure read (github unverified, right-size unknown) with every item in the same state.
# The comparison projection drops only right_size (the failing-gh leg still runs the real right-size).
bl_proj() { jq -c '[.items[] | del(.right_size)], .stale_runs, .totals, .item_count' <<<"$1"; }
BL_GH_FAIL=1 bl_run "$H" backlog --json --root "$T0"; BL_FAILDOC="$BL_OUT"
bl_s12() {
  : > "$BL/gh.log"; : > "$BL/rs.log"
  LOOMWRIGHT_RIGHT_SIZE_BIN="$BL/bin/rsize" bl_run "$1" backlog --json --offline --root "$T0"
  printf '%s %s %s %s %s' "$BL_RC" "$(grep -c . "$BL/gh.log")" "$(grep -c . "$BL/rs.log")" \
    "$(jq -r '"\(.github) \(.right_size) \([.items[] | select(.right_size != "unknown")] | length)"' <<<"$BL_OUT")" \
    "$([ "$(bl_proj "$BL_OUT")" = "$(bl_proj "$BL_FAILDOC")" ] && echo same-as-gh-failure)"
}
bl_is "BL12 --offline: exit 0, zero gh calls, zero right-size calls, github unverified, right_size unknown on the doc and every item, and every item's state/evidence equal the failing-gh read" \
  "$(bl_s12 "$H")" "0 0 0 unverified unknown 0 same-as-gh-failure"
bl_is "BL12 the failing-gh baseline really is the failure path (the comparison is not vacuous)" \
  "$(jq -r '"\(.github) \(.item_count)"' <<<"$BL_FAILDOC")" "unverified 24"
bl_mut_check "pin pa25 AC1: the --offline guard removed from _bl_context (both gh reads run)" \
  '  if [ "$offline" = 1 ]; then rc1=1; rc2=1' '  if false; then :' bl_s12 "0 0 0 unverified unknown 0 same-as-gh-failure"
bl_mut_check "pin pa25 AC1: the --offline guard removed from the right-size job" \
  '  if [ "$offline" = 1 ]; then rsz=unknown' '  if false; then :' bl_s12 "0 0 0 unverified unknown 0 same-as-gh-failure"
# every mode accepts it, with zero gh calls; the table header and --verify-list say unverified
bl_off() { : > "$BL/gh.log"; bl_run "$H" backlog "$@" --offline --root "$T0"; printf '%s:%s' "$BL_RC" "$(grep -c . "$BL/gh.log")"; }
bl_is "BL12 --offline is accepted with --state, --unknown, --verify-list [<item>] and the plain table (exit 0, zero gh calls each)" \
  "$(bl_off --json --state conflict) $(bl_off --unknown) $(bl_off --verify-list) $(bl_off --verify-list bl/14-open) $(bl_off)" "0:0 0:0 0:0 0:0 0:0"
bl_off --state conflict --json >/dev/null
bl_is "BL12 --offline --state keeps whole-tree totals and filters rows" \
  "$(jq -r '"\(.state_filter) \(.totals | add) \([.items[].state] | unique | join(",")) \(.items | length)"' <<<"$BL_OUT")" "conflict 24 conflict $(jq -r '.totals.conflict' <<<"$BL_FAILDOC")"
bl_run "$H" backlog --offline --root "$T0"
bl_is "BL12 the --offline table header reads github: unverified, right-size: unknown" "$(head -n1 <<<"$BL_OUT")" "backlog: 24 items — github: unverified — right-size: unknown"
bl_run "$H" backlog --verify-list bl/14-open --offline --root "$T0"
bl_is "BL12 --verify-list --offline says every candidate is unverified" \
  "$([ "$(grep -c '^  candidate: unverified ' <<<"$BL_OUT")" = "$(grep -c '^verify	' <<<"$BL_OUT")" ] && [ "$(grep -c '^verify	' <<<"$BL_OUT")" -gt 0 ] && echo all-unverified)" "all-unverified"
bl_run "$H" item-state bl/14-open --offline --root "$T0"
bl_is "BL12 item-state takes no --offline flag (usage error, exit 1, nothing on stdout)" "$BL_RC|$BL_OUT" "1|"

# ---- BL13 (dismissed-followups/01 AC1) a follow-up dismissed draft reads `follow_up` with an age. The
# fixture draft has the REAL shape (`## Status: proposed` first, then `- **Decision:** follow-up`); its
# run's ledger holds one follow-up row at 2026-10-20T10:00:00Z. LOOMWRIGHT_FOLLOWUP_NOW (followup.sh's
# clock seam) pins the clock at 2026-10-25T12:00:00Z (epoch 1792929600) ⇒ 5 whole days.
BL_FUN=1792929600
BL_FU="proposed/automate-2026-10-12-100000--17-in-flight-0a1b2c--dismissed-5e6f7a8b"
BL_FUEV="run automate-2026-10-12-100000, PR https://github.com/acme/widgets/pull/117"
bl_fu() { LOOMWRIGHT_FOLLOWUP_NOW="$BL_FUN" bl_run "$1" item-state "$BL_FU" --root "$2"; printf '%s' "$BL_OUT"; }
bl_is "BL13 a real-shape follow-up draft reads follow_up, aged from its ledger row's ts" \
  "$(bl_fu "$H" "$T0")" "follow_up	$BL_FU	follow-up 5d — $BL_FUEV"
bl_is "BL13 the fixture draft really has the real shape (## Status: proposed is its first status line)" \
  "$(grep -m1 '^## Status:' "$T0/.supervisor/requirements/$BL_FU.md")" "## Status: proposed"
bl_fu_state() { bl_fu "$1" "$T0" | cut -f1; }
bl_mut_check "pin AC1: the BL_S=follow_up assignment deleted" '    BL_S=follow_up' __DELETE__ bl_fu_state "follow_up"
# the follow_up test moved below the proposed test (one-line form of the move): a real draft reads proposed
bl_mut_check "pin AC1: follow_up decided AFTER the proposed first-status test" '  elif [ -n "$P_FU" ]; then' \
  '  elif [[ "$fs" =~ $_BL_RE_PROPOSED ]]; then BL_S=proposed; BL_E="$fs"; elif [ -n "$P_FU" ]; then' bl_fu_state "follow_up"
bl_s13k() { bl_run "$1" backlog --json --offline --root "$T0"; jq -r '.totals | keys_unsorted | join(" ")' <<<"$BL_OUT"; }
bl_mut_check "pin AC1: follow_up dropped from _BL_STATES (the totals key order)" \
  '_BL_STATES="done abandoned parked proposed follow_up brief_shipped' \
  '_BL_STATES="done abandoned parked proposed brief_shipped merged_unstamped pr_open in_flight conflict open unknown"' \
  bl_s13k "done abandoned parked proposed follow_up brief_shipped merged_unstamped pr_open in_flight conflict open unknown"
# no ledger ⇒ the draft's mtime, labelled. touch -t is POSIX (TZ=UTC pins its reading): 2026-10-15T00:00Z ⇒ 10d.
T13="$(bl_tree t13)"; BL_FUF="$T13/.supervisor/requirements/$BL_FU.md"
rm -f "$T13/.supervisor/automate/automate-2026-10-12-100000.dismissed-decisions"; TZ=UTC touch -t 202610150000 "$BL_FUF"
bl_is "BL13 no ledger ⇒ aged from the draft's mtime, labelled (mtime)" "$(bl_fu "$H" "$T13")" "follow_up	$BL_FU	follow-up 10d (mtime) — $BL_FUEV"
bl_s13m() { bl_fu "$1" "$T13" | cut -f3; }
bl_mut_check "pin AC1: the (mtime) label dropped" '    t, label = None, " (mtime)"' '    t, label = None, " ()"' bl_s13m "follow-up 10d (mtime) — $BL_FUEV"
# a readable ledger with no row for this draft ⇒ mtime too
printf 'other--dismissed-00000000.md\tfollow-up\t2026-10-01T00:00:00Z\n' > "$T13/.supervisor/automate/automate-2026-10-12-100000.dismissed-decisions"
bl_is "BL13 a readable ledger with no follow-up row for the draft ⇒ mtime" "$(bl_fu "$H" "$T13" | cut -f3)" "follow-up 10d (mtime) — $BL_FUEV"
# an EXISTING but unreadable ledger (a directory: unreadable even to root) ⇒ mtime, and it says so
rm -f "$T13/.supervisor/automate/automate-2026-10-12-100000.dismissed-decisions"; mkdir "$T13/.supervisor/automate/automate-2026-10-12-100000.dismissed-decisions"
bl_is "BL13 an unreadable ledger ⇒ aged from mtime, and the evidence says the ledger was unreadable" \
  "$(bl_fu "$H" "$T13")" "follow_up	$BL_FU	follow-up 10d (mtime — ledger unreadable) — $BL_FUEV"
bl_s13u() { bl_fu "$1" "$T13" | cut -f3; }
bl_mut_check "pin AC1: the unreadable-ledger label dropped" '        label = " (mtime — ledger unreadable)"' '        label = " (mtime — ledger)"' \
  bl_s13u "follow-up 10d (mtime — ledger unreadable) — $BL_FUEV"
# an undecided draft (same shape, Decision undecided) and the hand-written proposals still read proposed;
# a follow-up draft below proposed/ (not directly under it) is no follow-up draft; a done stamp still wins
BL_UND="proposed/automate-2026-10-12-100000--17-in-flight-0a1b2c--dismissed-9c9c9c9c"
sed 's/^- \*\*Decision:\*\* follow-up$/- **Decision:** undecided/' "$T0/.supervisor/requirements/$BL_FU.md" > "$T13/.supervisor/requirements/$BL_UND.md"
mkdir -p "$T13/.supervisor/requirements/proposed/sub"
cp "$T0/.supervisor/requirements/$BL_FU.md" "$T13/.supervisor/requirements/proposed/sub/x--dismissed-1f1f1f1f.md"
BL_DN="proposed/automate-2026-10-12-100000--17-in-flight-0a1b2c--dismissed-d0d0d0d0"
{ cat "$T0/.supervisor/requirements/$BL_FU.md"; printf '\n## Status: done\n'; } > "$T13/.supervisor/requirements/$BL_DN.md"
LOOMWRIGHT_FOLLOWUP_NOW="$BL_FUN" bl_run "$H" backlog --json --offline --root "$T13"
bl_is "BL13 undecided draft, hand-written proposals, a nested draft and a done-stamped follow-up draft read proposed / proposed / proposed / proposed / done" \
  "$(jq -r --arg u "$BL_UND" --arg d "$BL_DN" '[.items[] | select(.item == $u or .item == "proposed/bl-draft" or .item == "bl/04-proposed" or .item == "proposed/sub/x--dismissed-1f1f1f1f" or .item == $d)
      | (if .item == $u then "undecided" elif .item == $d then "done-stamped" else .item end) + "=" + .state] | sort | join(" ")' <<<"$BL_OUT")" \
  "bl/04-proposed=proposed done-stamped=done proposed/bl-draft=proposed proposed/sub/x--dismissed-1f1f1f1f=proposed undecided=proposed"
bl_is "BL13 totals still sum to item_count with follow_up in the set (27 items: the fixture's 24 + 3 drafts)" \
  "$(jq -r '"\(.totals | add) \(.item_count) \(.totals.follow_up) \(.totals.proposed)"' <<<"$BL_OUT")" "27 27 1 4"
LOOMWRIGHT_FOLLOWUP_NOW="$BL_FUN" bl_run "$H" backlog --json --offline --state follow_up --root "$T13"
bl_is "BL13 --state follow_up lists only the follow-up draft, totals whole-tree" \
  "$(jq -r '"\([.items[].item] | join(",")) \(.totals | add) \(.state_filter)"' <<<"$BL_OUT")" "$BL_FU 27 follow_up"
bl_is "BL13 the board never printed an absolute path for a follow-up row" "$(grep -c "$BL" <<<"$BL_OUT")" "0"
# ---- BL13u undecided_drafts counts only the drafts that still wait on a keep-or-drop decision: T13 holds
# one follow-up draft (decided: kept for later), one undecided draft, a nested --dismissed- file, two
# hand-written proposals and a done-stamped draft. Only the undecided one counts; --state never narrows it.
bl_is "BL13u undecided_drafts is 1 (the undecided draft only), whole-tree under --state follow_up" \
  "$(jq -r '.undecided_drafts' <<<"$BL_OUT")" "1"
bl_s13u2() { LOOMWRIGHT_FOLLOWUP_NOW="$BL_FUN" bl_run "$1" backlog --json --offline --root "$T13"; jq -r '"\(.undecided_drafts) \(.totals.follow_up) \(.totals.proposed)"' <<<"$BL_OUT"; }
bl_is "BL13u the board: 1 undecided draft beside 1 follow-up draft and 4 proposed items" "$(bl_s13u2 "$H")" "1 1 4"
bl_mut_check "pin: undecided_drafts counts every proposed item (the dismissed-draft filter dropped)" \
  '       undecided_drafts: ([$all[] | select(.state == "proposed" and (.item | test("^proposed/[^/]*--dismissed-[^/]*$")))] | length),' \
  '       undecided_drafts: ([$all[] | select(.state == "proposed")] | length),' bl_s13u2 "1 1 4"
bl_mut_check "pin: undecided_drafts counts a nested --dismissed- file" \
  '       undecided_drafts: ([$all[] | select(.state == "proposed" and (.item | test("^proposed/[^/]*--dismissed-[^/]*$")))] | length),' \
  '       undecided_drafts: ([$all[] | select(.state == "proposed" and (.item | test("^proposed/.*--dismissed-")))] | length),' bl_s13u2 "1 1 4"
bl_mut_check "pin: undecided_drafts counts follow-up drafts too" \
  '       undecided_drafts: ([$all[] | select(.state == "proposed" and (.item | test("^proposed/[^/]*--dismissed-[^/]*$")))] | length),' \
  '       undecided_drafts: ([$all[] | select((.state == "proposed" or .state == "follow_up") and (.item | test("^proposed/[^/]*--dismissed-[^/]*$")))] | length),' bl_s13u2 "1 1 4"
# The cockpit's two draft signals: a follow-up draft is kept for later (info, never "waiting for a
# decision"); only undecided_drafts is attention-worthy.
BL_CK="$(cd "$HERE/.." && pwd)/docs/cockpit.json"
bl_is "BL13u backlog-follow-up is info and does not say the drafts wait for a decision" \
  "$(jq -r '.signals[] | select(.id == "backlog-follow-up") | "\(.severity) \(.field) \(.explain | test("waiting for a decision"))"' "$BL_CK")" "info /totals/follow_up false"
bl_is "BL13u backlog-undecided-drafts reads /undecided_drafts > 0, attention, resolved by /backlog --state proposed" \
  "$(jq -r '.signals[] | select(.id == "backlog-undecided-drafts") | "\(.severity) \(.field) \(.op) \(.value) \(.resolve.command) \(.resolve.args | join(" "))"' "$BL_CK")" "attention /undecided_drafts gt 0 backlog --state proposed"
# ---- BL14 a merged-PR read of exactly _BL_PR_LIMIT entries may be truncated ⇒ github: unverified
mkdir -p "$BL/fix14" && cp -R "$BL_FIX/." "$BL/fix14/"
jq -n '[range(0; 1000) | {number: (. + 5000), url: ("https://github.com/acme/widgets/pull/" + ((. + 5000) | tostring)), title: "old", headRefName: ("old-" + tostring)}]' > "$BL/fix14/gh/merged.json"
BL_FIXDIR_OVR="$BL/fix14" bl_run "$H" backlog --json --root "$T0"
bl_is "BL14 a merged-PR list as long as the read's --limit ⇒ github unverified (it may be truncated), never verified" "$(jq -r '.github' <<<"$BL_OUT")" "unverified"
jq '.[0:999]' "$BL/fix14/gh/merged.json" > "$BL/fix14/gh/m" && mv "$BL/fix14/gh/m" "$BL/fix14/gh/merged.json"
BL_FIXDIR_OVR="$BL/fix14" bl_run "$H" backlog --json --root "$T0"
bl_is "BL14 one entry under the --limit ⇒ github verified" "$(jq -r '.github' <<<"$BL_OUT")" "verified"
# ---- BL15 a backlog-stamp killed while it holds the item lock removes that lock (its exit trap)
. "$HERE/wait-lib.sh"
# the cp stub parks on a gate file (clock-bounded) instead of a fixed sleep: the lock is held for as
# long as the leg needs, and the gate opens only after the TERM is sent
T15="$(bl_tree t15)"; mkdir -p "$BL/slowbin"; BL_GATE15="$BL/slowbin/gate"; BL_CPPID15="$BL/slowbin/cp.pid"
printf '#!/usr/bin/env bash
echo $$ > %s
end=$(( $(date +%%s) + 30 ))
while [ ! -e %s ] && [ "$(date +%%s)" -lt "$end" ]; do sleep 0.05; done
exec %s "$@"
' "$BL_CPPID15" "$BL_GATE15" "$(command -v cp)" > "$BL/slowbin/cp"; chmod +x "$BL/slowbin/cp"
PATH="$BL/slowbin:$PATH" bash "$H" backlog-stamp bl/14-open abandoned --reason gone --root "$T15" --confirm >/dev/null 2>&1 &
BL_PID=$!; BL_LK15="$T15/.supervisor/requirements/bl/14-open.md.backlog-stamp.lock"
# wait on the cp stub's pid file, not the lock: the lock appears just before the traps are set, and
# the stub starts only after them, so a TERM sent from here always finds the trap in place
wait_for_cmd 10 test -s "$BL_CPPID15"
BL_HELD="$([ -e "$BL_LK15" ] && echo held || echo never)"
# bash runs the TERM trap only once its foreground child returns, so the gate opens after the kill
# and before the wait (the fixed sleep this replaces released the child the same way, by time)
kill -TERM "$BL_PID" 2>/dev/null; : > "$BL_GATE15"; wait "$BL_PID" 2>/dev/null
[ -s "$BL_CPPID15" ] && wait_for_pid_gone "$(cat "$BL_CPPID15")" 35
bl_is "BL15 a TERM while backlog-stamp holds the lock ⇒ the lock is removed (a later stamp is not refused)" \
  "$BL_HELD $([ -e "$BL_LK15" ] && echo left || echo removed)" "held removed"
# ---- BL16 positive control for the calendar check: a leap-year February 29 is stamped
T16="$(bl_tree t16)"
bl_run "$H" backlog-stamp bl/11-conflict kept-open --supersedes automate-2026-09-01-100000 --date 2024-02-29 --root "$T16" --confirm
bl_is "BL16 kept-open --date 2024-02-29 (a leap day) ⇒ stamped" "$BL_RC $(grep -c '^- \*\*Kept open:\*\* 2024-02-29 ' "$T16/.supervisor/requirements/bl/11-conflict.md")" "0 1"
# ---- BL17 a refusal that released the lock never removes a lock another stamp took afterwards:
# cp fails (the write-failed path), and an rm stub plants a foreign lock right after our release —
# the exit trap must leave it alone
T17="$(bl_tree t17)"; mkdir -p "$BL/bin17"; BL_LK17="$T17/.supervisor/requirements/bl/14-open.md.backlog-stamp.lock"
printf '#!/usr/bin/env bash\nexit 1\n' > "$BL/bin17/cp"
printf '#!/usr/bin/env bash
%s "$@"; rc=$?
for a in "$@"; do
  case "$a" in *.backlog-stamp.lock) [ -e %s ] || { echo foreign-holder > "$a"; : > %s; } ;; esac
done
exit $rc
' "$(command -v rm)" "$BL/bin17/planted" "$BL/bin17/planted" > "$BL/bin17/rm"
chmod +x "$BL/bin17/cp" "$BL/bin17/rm"
PATH="$BL/bin17:$PATH" bash "$H" backlog-stamp bl/14-open abandoned --reason gone --root "$T17" --confirm >"$BL/out17" 2>&1; BL_RC17=$?
bl_is "BL17 write failed ⇒ exit 1, the item unchanged, and a lock planted after our release survives our exit" \
  "$BL_RC17 $(grep -c 'write failed' "$BL/out17") $(grep -c 'ABANDONED' "$T17/.supervisor/requirements/bl/14-open.md") $(cat "$BL_LK17" 2>/dev/null || echo removed)" \
  "1 1 0 foreign-holder"
# ---- BL18 a `## Status:` line inside a closed code fence is a quotation, never the item's status:
# the first-line rules (parked / open / off-enum) and the displayed terminal line read only unfenced
# lines, as status-stamp.sh's status_unfenced does (and requirement-heading.sh's writer). A fence that
# never closes keeps its lines. Each item quotes an example ABOVE its real status line.
T18="$(bl_tree t18)"; BL_D18="$T18/.supervisor/requirements/fz"; mkdir -p "$BL_D18"
printf '# a\n\nLegend:\n```\n## Status: pending\n```\n\n## Status: parked (owner decision)\n' > "$BL_D18/01-example-then-parked.md"
printf '# b\n\nLegend:\n~~~\n## Status: parked (example)\n~~~\n\n## Status: pending\n' > "$BL_D18/02-example-then-pending.md"
printf '# c\n\n```\n## Status: parked (inside a fence that never closes)\n' > "$BL_D18/03-unclosed-fence.md"
printf '# d\n\n## Status: done\n- **PR:** https://github.com/acme/widgets/pull/1\n\n```\n## Status: done_with_escalation — ABANDONED (example)\n```\n' > "$BL_D18/04-done-then-example.md"
printf '# e\n\n```\n## Status: pending\n```\n\n## Status: someday\n' > "$BL_D18/05-example-then-off-enum.md"
bl_s18() { local i out=""; for i in 01-example-then-parked 02-example-then-pending 03-unclosed-fence 04-done-then-example 05-example-then-off-enum; do
  bl_run "$1" item-state "fz/$i" --root "$T18"; out="$out$(cut -f1 <<<"$BL_OUT") "; done; printf '%s' "$out"; }
bl_is "BL18 an example status line in a closed fence is ignored: parked / open / unclosed-fence parked / done (not abandoned) / unknown (not open)" \
  "$(bl_s18 "$H")" "parked open parked done unknown "
bl_run "$H" item-state fz/04-done-then-example --root "$T18"
bl_is "BL18 the done item's evidence is its real stamp, not the fenced example" "$(cut -f3 <<<"$BL_OUT")" "## Status: done"
# ---- BL19 branch mode: the stamp writes THROUGH the metadata branch. 2026-12-17: a stamp edited the
# requirement file locally while origin/loomwright-meta already held the lane trail's `## Status: done`,
# so the next /automate start failed `meta-entry: failed — conflict` on it. Now the stamp pulls first
# (an item already done on the branch is refused, nothing written) and publishes what it wrote, so the
# next meta-entry pulls clean either way. Hermetic: a LOCAL bare origin, never GitHub.
B19="$BL/bm19"; mkdir -p "$B19/home"
b19_env() { env HOME="$B19/home" GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@test.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@test.invalid "$@"; }
b19_world() {  # <dir> — origin (main + an initialised loomwright-meta) + clones work and lane
  local w="$1"
  mkdir -p "$w"
  b19_env git init -q --bare "$w/origin.git"
  git --git-dir="$w/origin.git" symbolic-ref HEAD refs/heads/main
  b19_env git init -q "$w/seed"
  (
    cd "$w/seed" || exit 1
    git symbolic-ref HEAD refs/heads/main
    printf '.supervisor/\n' > .gitignore
    b19_env bash "$HERE/setup-memory.sh" --root "$w/seed" apply --branch-mode loomwright-meta
    rm -f .gitignore.backup.*
    echo code > app.txt
    b19_env git add .gitignore app.txt && b19_env git commit -qm code
    git remote add origin "$w/origin.git" && b19_env git push -q origin main
    b19_env bash "$HERE/meta-sync.sh" init --root "$w/seed"
  ) >/dev/null 2>&1
  b19_env git clone -q "$w/origin.git" "$w/work" >/dev/null 2>&1
  b19_env git clone -q "$w/origin.git" "$w/lane" >/dev/null 2>&1
  mkdir -p "$w/lane/.supervisor/requirements/rq"
  printf '# Item one\n\n## Status: pending\n' > "$w/lane/.supervisor/requirements/rq/01-item.md"
  b19_env bash "$HERE/meta-sync.sh" push --root "$w/lane" --branch loomwright-meta >/dev/null 2>&1
  (cd "$w/work" && b19_env bash "$H" meta-entry --root "$w/work") >/dev/null 2>&1
}
b19_meta_file() { git --git-dir="$1/origin.git" show refs/heads/loomwright-meta:.supervisor/requirements/rq/01-item.md 2>/dev/null; }
b19_leg_a() {  # <helpers> — meta ALREADY holds the done stamp (the lane trail wrote it); prints rc, the next entry, the done-count here
  local w="$B19/a-$RANDOM" rc=0 e
  b19_world "$w"
  printf '\n## Status: done\n- **PR:** https://github.com/owner/repo/pull/119\n' >> "$w/lane/.supervisor/requirements/rq/01-item.md"
  b19_env bash "$HERE/meta-sync.sh" push --root "$w/lane" --branch loomwright-meta >/dev/null 2>&1
  (cd "$w/work" && b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/owner/repo/pull/119 --root "$w/work" --confirm) >/dev/null 2>&1 || rc=$?
  e="$(cd "$w/work" && b19_env bash "$H" meta-entry --root "$w/work" 2>/dev/null)"
  printf '%s|%s|%s' "$rc" "$e" "$(grep -c '^## Status: done' "$w/work/.supervisor/requirements/rq/01-item.md")"
}
bl_is "BL19 branch mode, meta already done: the stamp pulls, refuses (nothing new written) and the next meta-entry pulls clean" \
  "$(b19_leg_a "$H")" "1|meta-entry: pulled loomwright-meta|1"
b19_leg_b() {  # <helpers> — meta still pending: the stamp publishes; prints the stamp's meta-publish line, the branch's done-count, the next entry
  local w="$B19/b-$RANDOM" out e
  b19_world "$w"
  out="$(cd "$w/work" && b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/owner/repo/pull/120 --root "$w/work" --confirm 2>/dev/null | grep -c '^backlog-stamp: meta-publish: pushed loomwright-meta ')"
  e="$(cd "$w/work" && b19_env bash "$H" meta-entry --root "$w/work" 2>/dev/null)"
  printf '%s|%s|%s|%s' "$out" "$(b19_meta_file "$w" | grep -c '^## Status: done')" "$e" "$(ls "$w/work/.supervisor" | grep -c '^backlog-stamp-publish\.')"
}
bl_is "BL19 branch mode, meta pending: the stamp publishes the item to loomwright-meta, keeps no path list, and the next meta-entry pulls clean" \
  "$(b19_leg_b "$H")" "1|1|meta-entry: pulled loomwright-meta|0"
b19_leg_refuse() {  # <helpers> <unknown|unreachable> — prints rc, the refusal line count, unchanged-or-written
  local w="$B19/r-$RANDOM" rc=0 out f before
  b19_world "$w"; f="$w/work/.supervisor/requirements/rq/01-item.md"; before="$(cksum < "$f")"
  case "$2" in
    unknown) awk '{print} index($0, "# loomwright-meta-branch: ") == 1 {print "# loomwright-meta-branch: other"}' "$w/work/.gitignore" > "$w/g" && mv "$w/g" "$w/work/.gitignore" ;;
    unreachable) git -C "$w/work" remote set-url origin "$w/no-such-origin.git" ;;
  esac
  out="$(cd "$w/work" && b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/owner/repo/pull/121 --root "$w/work" --confirm 2>&1)" || rc=$?
  case "$2" in
    unknown) n="$(printf '%s\n' "$out" | grep -c 'refused — branch mode unknown (.*); nothing written')" ;;
    unreachable) n="$(printf '%s\n' "$out" | grep -c 'refused — the loomwright-meta pull failed (.*); nothing written')" ;;
  esac
  printf '%s|%s|%s' "$rc" "$n" "$([ "$(cksum < "$f")" = "$before" ] && echo unchanged || echo written)"
}
bl_is "BL19 branch mode unknown (two mode lines) ⇒ refused, exit 1, nothing written" "$(b19_leg_refuse "$H" unknown)" "1|1|unchanged"
bl_is "BL19 the metadata pull fails (origin unreachable) ⇒ refused, exit 1, nothing written" "$(b19_leg_refuse "$H" unreachable)" "1|1|unchanged"
# mutation control: a pull failure that is ignored (the refusal arm deleted) stamps the item — the leg above turns red
b19_mut() { b19_leg_refuse "$1" unreachable; }
bl_mut_check "pin BL19: the failed-pull refusal deleted" '    _bl_fail backlog-stamp "refused — the ${mode#on } pull failed' __DELETE__ b19_mut "1|1|unchanged"
# an /automate lane checkout (lane-info exits 0): the stamp is written locally and NOTHING syncs — no pull, no publish
# (a lane publishes at wave end, as meta-publish skips it); a meta-sync spy logs any call
printf '#!/usr/bin/env bash\necho "$1" >> "%s/spy.log"\nexit 0\n' "$B19" > "$B19/spy-meta-sync.sh"
b19_leg_lane() {  # <helpers> — prints rc, the meta-sync calls, the done-count here, any meta-publish line count
  local w="$B19/l-$RANDOM" rc=0 out
  b19_world "$w"; rm -f "$B19/spy.log"
  printf '{"schema_version":1,"run_id":"automate-2026-11-28-000000"}\n' > "$w/work/.supervisor/lane.json"
  out="$(cd "$w/work" && LOOMWRIGHT_META_SYNC_BIN="$B19/spy-meta-sync.sh" b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/owner/repo/pull/122 --root "$w/work" --confirm 2>&1)" || rc=$?
  printf '%s|%s|%s|%s' "$rc" "$(paste -sd ',' - < "$B19/spy.log" 2>/dev/null)" "$(grep -c '^## Status: done' "$w/work/.supervisor/requirements/rq/01-item.md")" "$(printf '%s\n' "$out" | grep -c 'meta-publish')"
}
bl_is "BL19 an /automate lane checkout ⇒ stamped locally, no meta-sync pull or publish" "$(b19_leg_lane "$H")" "0||1|0"
bl_mut_check "pin BL19: the lane skip in _bl_meta_pull deleted" '  if bash "$here/automate-lanes.sh" lane-info --root "$root" >/dev/null 2>&1; then return 0; fi' __DELETE__ b19_leg_lane "0||1|0"
# a failed publish: the printed retry command must still run as printed (its --paths-from list kept) and land the stamp
printf '#!/usr/bin/env bash\n[ "$1" = push ] && { echo "meta_sync: push_failed (stub)" >&2; exit 1; }\nexec bash %s "$@"\n' "$HERE/meta-sync.sh" > "$B19/push-fails.sh"
b19_leg_retry() {  # <helpers> — prints the FAILED line count, the retry's exit, the branch's done-count after it
  local w="$B19/p-$RANDOM" out cmd rc=0
  b19_world "$w"
  out="$(cd "$w/work" && LOOMWRIGHT_META_SYNC_BIN="$B19/push-fails.sh" b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/owner/repo/pull/123 --root "$w/work" --confirm 2>&1)"
  cmd="$(printf '%s\n' "$out" | sed -n 's/^backlog-stamp: meta-publish: FAILED — .*; retry: \(bash .*\)$/\1/p' | sed "s#$B19/push-fails.sh#$HERE/meta-sync.sh#")"
  (cd "$w/work" && b19_env bash -c "$cmd") >/dev/null 2>&1 || rc=$?
  printf '%s|%s|%s' "$(printf '%s\n' "$out" | grep -c '^backlog-stamp: meta-publish: FAILED — ')" "$rc" "$(b19_meta_file "$w" | grep -c '^## Status: done')"
}
bl_is "BL19 a failed publish ⇒ its printed retry command runs as printed and lands the stamp on loomwright-meta" "$(b19_leg_retry "$H")" "1|0|1"
bl_mut_check "pin BL19: the path list removed unconditionally" '      case "$a" in "meta-publish: FAILED — "*"; retry: "*) ;; *) rm -f "$tmp" ;; esac' '      rm -f "$tmp"' b19_leg_retry "1|0|1"
# a blocked (scrub-hit) publish prints no retry command, so it leaves no path list behind
b19_leg_blocked() {  # <helpers> — prints the blocked line count and the path lists left
  local w="$B19/s-$RANDOM" out
  b19_world "$w"
  out="$(cd "$w/work" && b19_env bash "$1" backlog-stamp rq/01-item done --pr https://github.com/acme/secret/pull/124 --root "$w/work" --confirm 2>&1)"
  printf '%s|%s' "$(printf '%s\n' "$out" | grep -c '^backlog-stamp: meta-publish: blocked — scrub hit')" "$(ls "$w/work/.supervisor" | grep -c '^backlog-stamp-publish\.')"
}
bl_is "BL19 a blocked publish (scrub hit) ⇒ no path list left behind" "$(b19_leg_blocked "$H")" "1|0"
[ -n "${B19_KEEP:-}" ] || rm -rf "$B19"
rm -rf "$BL"
