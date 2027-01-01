declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/18-per-pr-mode.sh — sourced by test-automate-lanes.sh (needs only 00-shared's helpers and
# the base fixture's primary $P).
#
# PP — per-PR mode: the automation profile's `wave: off` (lanes.md "Per-PR mode"). The FIRST lane-create of an
# N > 1 run records `- wave_mode: off (source: profile)` once (never `on`, never on a run that already has lanes,
# never in single-lane mode); its lanes carry `"per_pr": true`, so lane-park reads awaiting_merge, current-set
# refuses ready_for_release and wave-build refuses the parent; lane-status --json carries `wave_mode`; and
# lane-base-check names every lane parked awaiting_merge whose PR is behind the base (its merge queue).
echo "-- PP. per-PR mode (the profile's wave: off)"
mkdir -p "$T/pp"
# the profile seam (LOOMWRIGHT_LANES_PROFILE): prints the `get <root> wave` line PP_WAVE names, else the default
cat > "$T/pp/profile.sh" <<'EOF'
#!/usr/bin/env bash
echo "profile $*" >> "$PP_PROFILE_LOG"
# the merge setting's read (lane-create's _lanes_auto_merge, `get <root> merge --value`): PP_MERGE, default ask
if [ "$1 $3" = "get merge" ]; then echo "${PP_MERGE:-ask}"; exit 0; fi
[ "$1 $3" = "get wave" ] || exit 2
case "${PP_WAVE:-}" in
  off) echo "wave: off (source: profile)" ;;
  on) echo "wave: on (source: profile)" ;;
  bad) echo "automation_profile_malformed — x"; echo "wave: on (source: default)" ;;
  *) echo "wave: on (source: default)" ;;
esac
EOF
chmod +x "$T/pp/profile.sh"; export PP_PROFILE_LOG="$T/pp/profile.log"; : > "$PP_PROFILE_LOG"
pp() { [ "$1" != lane-create ] || [ -n "${TAL_SOLO:-}" ] || { TAL_SOLO=1 tal_solo "$2" pp "$@"; return; }
  LOOMWRIGHT_LANES_PROFILE="$T/pp/profile.sh" LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" bash "$S" "$@" 2>&1; }
pp_parent() { # <parent_id> <N> — a running parent run file with `- parallel: <N>` and the two items queued
  printf '# Automate Run: %s\n\n## Status: running\n\n## Run Config\n- parallel: %s\n\n## Queue\n- [ ] reqs/a.md\n- [ ] reqs/b.md\n\n## Current\n- item: null | status: null\n- pause_reason: null\n\n## Progress\n- 2026-12-15T00:00:00Z run created\n' "$1" "$2" > "$P/.supervisor/automate/$1.md"
}
rc_lines() { awk '/^## / { c = ($0 ~ /^## Run Config/); next } c && /wave_mode/' "$1" | tr '\n' '|'; }

# PP1 profile off, N = 2, an empty lane table ⇒ the line is recorded once, the lane is per_pr
PPA=automate-2026-12-15-100000; RFA="$P/.supervisor/automate/$PPA.md"; LRA="$T/work/primary-lanes/$PPA"
pp_parent "$PPA" 2
out="$(PP_WAVE=off pp lane-create "$RFA" "$(tal_item 1)" 1 --parallel 2)"; rc=$?
check "PP1 lane-create --parallel 2 with the profile's wave: off ⇒ exit 0, lane.json per_pr: true, no single_lane" \
  "$rc:$(jq -c '[.per_pr, has("single_lane"), .parallel]' "$LRA/L1/.supervisor/lane.json")" "0:[true,false,2]"
has "PP1b … its output says wave=off" "$out" "policy=none wave=off"
check "PP1c … ## Run Config records ONE wave_mode: off (source: profile) line" "$(rc_lines "$RFA")" "- wave_mode: off (source: profile)|"
check "PP1d … and ONE wave mode Progress line" "$(grep -c ' wave mode: off (source: profile) — each lane parks on its own PR' "$RFA" | tr -d ' ')" 1
check "PP1e … per_pr is appended after the fixed keys (single_lane's slot), every other key in today's order" \
  "$(jq -c 'keys_unsorted' "$LRA/L1/.supervisor/lane.json")" \
  '["schema_version","lane","run_id","parent_run_id","primary","parallel","max_tokens","created","policy","per_pr"]'
# PP2 the second lane reads the RECORDED line, not the profile: a later profile flip changes nothing
: > "$PP_PROFILE_LOG"
out="$(PP_WAVE=on pp lane-create "$RFA" "$(tal_item 2)" 2 --parallel 2)"; rc=$?
check "PP2 the run's second lane under a profile now reading on ⇒ still per_pr, the line unchanged, the profile not read" \
  "$rc:$(jq -c '.per_pr' "$LRA/L2/.supervisor/lane.json"):$(rc_lines "$RFA"):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" \
  "0:true:- wave_mode: off (source: profile)|:0"
# PP3 the park seam and the ready_for_release refusal in a per_pr lane
check "PP3 lane-park --root <per_pr lane> ⇒ awaiting_merge" "$(pp lane-park --root "$LRA/L1"; echo "rc=$?")" "awaiting_merge
rc=0"
mkdir -p "$T/pp/false/.supervisor"; printf '{"schema_version": 1, "parallel": 2, "per_pr": false}\n' > "$T/pp/false/.supervisor/lane.json"
check "PP3b per_pr false (or any non-true) ⇒ ready_for_release" "$(pp lane-park --root "$T/pp/false")" ready_for_release
PPC="$LRA/L1/.supervisor/automate/$PPA-L1.md"
printf '# Automate Run: %s\n\n## Status: running\n\n## Queue\n- [ ] reqs/a.md\n\n## Current\n- item: reqs/a.md | status: running | pr: null | branch: null\n- pause_reason: null\n\n## Progress\n- t0 picked reqs/a.md\n' "$PPA-L1" > "$PPC"
PPC0="$(cksum < "$PPC")"; PPPR=https://github.com/o/r/pull/77
out="$(bash "$SC/automate-helpers.sh" current-set "$PPC" --item reqs/a.md --status ready_for_release --pause-reason ready_for_release 2>&1 >/dev/null)"; rc=$?
check "PP3c current-set ready_for_release in a per_pr lane ⇒ exit 1, file byte-unchanged, ONE stderr line naming per_pr" \
  "$rc:$(cksum < "$PPC"):$(printf '%s\n' "$out" | grep -c . | tr -d ' '):$(printf '%s' "$out" | grep -c 'per_pr' | tr -d ' ')" "1:$PPC0:1:1"
out="$(bash "$SC/automate-helpers.sh" current-set "$PPC" --item reqs/a.md --status awaiting_merge --pr "$PPPR" --branch feature/a --pause-reason awaiting_merge 2>&1)"; rc=$?
check "PP3d … the awaiting_merge park is written" "$rc:$out" "0:current-set: written"
# PP4 wave-build refuses a wave_mode: off parent before reading anything; lane-status --json says wave_mode off
out="$(bash "$SC/automate-wave.sh" wave-build "$RFA" 2>&1)"; rc=$?
check "PP4 wave-build on a wave_mode: off parent ⇒ refused, exit 1" "$rc:$(printf '%s\n' "$out" | tail -1)" \
  "1:wave-build: refused — per-PR mode (wave_mode: off — no wave PR; each lane PR merges on its own)"
j="$(pp lane-status "$RFA" --json)"
check "PP4b lane-status --json: wave_mode off, next_wave null" "$(jq -c '[.wave_mode, .next_wave]' <<<"$j")" '["off",null]'

# PP5 profile on (or unreadable) ⇒ nothing recorded, parent byte-unchanged, no per_pr (today's wave mode)
PPB=automate-2026-12-15-110000; RFB="$P/.supervisor/automate/$PPB.md"; LRB="$T/work/primary-lanes/$PPB"
pp_parent "$PPB" 2; B0="$(cksum < "$RFB")"
out="$(PP_WAVE=on pp lane-create "$RFB" "$(tal_item 1)" 1 --parallel 2)"; rc=$?
check "PP5 the profile's wave: on ⇒ parent byte-unchanged, no per_pr key" "$rc:$(cksum < "$RFB"):$(jq -c 'has("per_pr")' "$LRB/L1/.supervisor/lane.json")" "0:$B0:false"
check "PP5b … lane-status --json: wave_mode null, next_wave names the lane" "$(pp lane-status "$RFB" --json | jq -c '[.wave_mode, .next_wave.lanes]')" '[null,["L1"]]'
# PP6 a run that already has lanes and no line stays in wave mode even when the profile now reads off
: > "$PP_PROFILE_LOG"
out="$(PP_WAVE=off pp lane-create "$RFB" "$(tal_item 2)" 2 --parallel 2)"; rc=$?
check "PP6 a run with lanes and no wave_mode line ⇒ never flips: no line written, no per_pr, the profile not read" \
  "$rc:$(cksum < "$RFB"):$(jq -c 'has("per_pr")' "$LRB/L2/.supervisor/lane.json"):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" "0:$B0:false:0"
# PP7 a malformed profile reads its default (on): nothing recorded
PPD=automate-2026-12-15-120000; RFD="$P/.supervisor/automate/$PPD.md"; LRD="$T/work/primary-lanes/$PPD"
pp_parent "$PPD" 3; D0="$(cksum < "$RFD")"
out="$(PP_WAVE=bad pp lane-create "$RFD" "$(tal_item 1)" 1 --parallel 3)"; rc=$?
check "PP7 a malformed profile (default on) ⇒ nothing recorded, no per_pr" "$rc:$(cksum < "$RFD"):$(jq -c 'has("per_pr")' "$LRD/L1/.supervisor/lane.json")" "0:$D0:false"
# PP8 single-lane mode never reads the key
PPE=automate-2026-12-15-130000; RFE="$P/.supervisor/automate/$PPE.md"; LRE="$T/work/primary-lanes/$PPE"
pp_parent "$PPE" 1; E0="$(cksum < "$RFE")"; : > "$PP_PROFILE_LOG"
out="$(PP_WAVE=off pp lane-create "$RFE" "$(tal_item 1)" 1 --parallel 1)"; rc=$?
check "PP8 --parallel 1 with the profile's wave: off ⇒ single_lane only, nothing recorded, the profile not read" \
  "$rc:$(jq -c '[.single_lane, has("per_pr")]' "$LRE/L1/.supervisor/lane.json"):$(cksum < "$RFE"):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" "0:[true,false]:$E0:0"
# PP9 the real automation-profile.sh feeds the record (no seam): an unresolvable slug reads the default ⇒ nothing
PPF=automate-2026-12-15-140000; RFF="$P/.supervisor/automate/$PPF.md"; LRF="$T/work/primary-lanes/$PPF"
pp_parent "$PPF" 2; F0="$(cksum < "$RFF")"
out="$(LOOMWRIGHT_LANES_HELPERS="$SC/automate-helpers.sh" tal_solo "$RFF" bash "$S" lane-create "$RFF" "$(tal_item 1)" 1 --parallel 2 2>&1)"; rc=$?
check "PP9 the real profile reader on a repo with no owner/repo origin ⇒ default on, nothing recorded" "$rc:$(cksum < "$RFF"):$(jq -c 'has("per_pr")' "$LRF/L1/.supervisor/lane.json")" "0:$F0:false"

# PP9b the wave_mode line goes through runfile-write (the parent run file's one writer path): a helpers seam whose
# runfile-write refuses the content carrying wave_mode (every other write passes) => nothing recorded, the lane a wave lane (no per_pr); a raw mv would have written it
printf '#!/usr/bin/env bash\nif [ "$1" = runfile-write ]; then c="$(cat)"; case "$c" in *wave_mode:*) echo "runfile-write: refused (test seam)" >&2; exit 1 ;; esac; printf "%%s\\n" "$c" | exec bash "%s/automate-helpers.sh" "$@"; fi\nexec bash "%s/automate-helpers.sh" "$@"\n' "$SC" "$SC" > "$T/pp/helpers-refuse.sh"
chmod +x "$T/pp/helpers-refuse.sh"
PPR=automate-2026-12-15-150000; RFR="$P/.supervisor/automate/$PPR.md"
pp_parent "$PPR" 2
out="$(PP_WAVE=off LOOMWRIGHT_LANES_PROFILE="$T/pp/profile.sh" LOOMWRIGHT_LANES_HELPERS="$T/pp/helpers-refuse.sh" tal_solo "$RFR" bash "$S" lane-create "$RFR" "$(tal_item 1)" 1 --parallel 2 2>&1)"; rc=$?
check "PP9b a refused runfile-write ⇒ no wave_mode line, no wave mode Progress line, no per_pr" \
  "$rc:$(rc_lines "$RFR"):$(grep -c ' wave mode: off' "$RFR" | tr -d ' '):$(jq -c 'has("per_pr")' "$T/work/primary-lanes/$PPR/L1/.supervisor/lane.json")" "0::0:false"

# PP10 lane-base-check: the merge queue. A stub gh answers `pr view <pr> --json headRefOid` and the compare.
cat > "$T/pp/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >> "$PP_GH_LOG"
case "$1 $2" in
  "pr view") case "$*" in *"--json headRefOid"*) ;; *"--json mergeable"*) echo "${PP_HM_MERGEABLE:-MERGEABLE}"; exit 0 ;; *) echo '{"state":"OPEN","mergedAt":null}'; exit 0 ;; esac  # lane-status's reconcile read
    case "$3" in *pull/77) echo "$PP_HEAD77" ;; *pull/78) echo "$PP_HEAD78" ;; *) exit 1 ;; esac ;;
  "api repos/o/r/compare/main..."*) h="${2##*...}"
    if [ "$h" = "$PP_HEAD77" ]; then printf '{"behind_by": %s}\n' "${PP_BEHIND77:-0}"; elif [ "$h" = "$PP_HEAD78" ]; then echo '{"behind_by": 0}'; else exit 1; fi ;;
  "api repos/o/r/compare/"*) [ -n "${PP_HM_STATUS:-}" ] || exit 1   # the head-moved read: <lane HEAD>...<PR head>
    printf '{"status": "%s", "behind_by": %s}\n' "$PP_HM_STATUS" "${PP_HM_BEHIND:-0}" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/pp/gh"; export PP_GH_LOG="$T/pp/gh.log"; : > "$PP_GH_LOG"
export PP_HEAD77=1111111111111111111111111111111111111111 PP_HEAD78=2222222222222222222222222222222222222222
PPC2="$LRA/L2/.supervisor/automate/$PPA-L2.md"
printf '# Automate Run: %s\n\n## Status: paused\n\n## Queue\n- [ ] reqs/b.md\n\n## Current\n- item: reqs/b.md | status: awaiting_merge | pr: https://github.com/o/r/pull/78 | branch: feature/b\n- pause_reason: awaiting_merge\n\n## Progress\n- t0 picked reqs/b.md\n' "$PPA-L2" > "$PPC2"
bc() { LOOMWRIGHT_GH_BIN="$T/pp/gh" pp lane-base-check "$@"; }
# both lanes as launched-then-exited (column 8), so lane-status reads their run files' parks, not `created`
awk -F'\t' -v OFS='\t' '$1 == "L1" || $1 == "L2" { $8 = "launched" } { print }' "$P/.supervisor/automate/$PPA.lanes" > "$T/pp/lt" \
  && mv "$T/pp/lt" "$P/.supervisor/automate/$PPA.lanes"
out="$(PP_BEHIND77=3 bc "$RFA")"; rc=$?
has "PP10 a lane parked awaiting_merge 3 commits behind main ⇒ ONE re-pass line naming its resume" "$out" \
  "lane-base-check: re-pass — L1 $PPPR is 3 commit(s) behind main — lane-launch $LRA/L1 --owner-command '<cmd>' --resume-run $PPA-L1"
has "PP10b … a lane that contains main ⇒ current" "$out" "lane-base-check: current — L2 https://github.com/o/r/pull/78 contains main"
check "PP10c … the count line last, exit 0" "$rc:$(printf '%s\n' "$out" | tail -1)" "0:lane-base-check: 1 to re-pass"
out="$(PP_BEHIND77=0 bc "$RFA")"
check "PP10d nothing behind ⇒ 0 to re-pass" "$(printf '%s\n' "$out" | tail -1)" "lane-base-check: 0 to re-pass"
out="$(PP_HEAD77=nothex bc "$RFA")"
has "PP10e an unreadable head ⇒ unknown, never a re-pass" "$out" "lane-base-check: unknown — L1 $PPPR: its head is unreadable"
check "PP10f … and it is not counted" "$(printf '%s\n' "$out" | tail -1)" "lane-base-check: 0 to re-pass"
: > "$PP_GH_LOG"
out="$(bc "$RFB")"; rc=$?
check "PP10g a wave-mode run ⇒ ONE skipped line, exit 0, no gh call" "$rc:$out:$(grep -c . "$PP_GH_LOG" | tr -d ' ')" \
  "0:lane-base-check: skipped — not per-PR mode (## Run Config has no wave_mode: off): the wave PR integrates the lanes:0"
out="$(bc "$T/pp/nope.md")"; rc=$?
check "PP10h a missing parent run file ⇒ refused, exit 1" "$rc:${out%% — *}" "1:lane-base-check: refused"
out="$(bash "$SC/automate-helpers.sh" lane-base-check "$RFB" 2>&1)"
check "PP10i reached through the automate-helpers.sh dispatch arm" "$out" \
  "lane-base-check: skipped — not per-PR mode (## Run Config has no wave_mode: off): the wave PR integrates the lanes"
# PP10j-n the head-moved re-pass (run automate-2026-12-17-202218, lane L2, PR #1233): a lane PR whose head moved ON THE
# FORGE past the lane's checkout (the owner's "Update branch") was never named — it is not behind its base, so the lane
# sat parked with the new head's review unread. The compare <lane HEAD>...<PR head> reading `ahead` / behind_by 0 names
# it, awaiting_merge or escalated on a head-tied check cause; `diverged`, or an escalated `other`, is not named.
L1H="$(git -C "$LRA/L1" rev-parse --short=8 HEAD)"; L2H="$(git -C "$LRA/L2" rev-parse --short=8 HEAD)"
out="$(PP_HM_STATUS=ahead bc "$RFA")"
has "PP10j a lane whose PR head moved on the forge past its checkout ⇒ ONE head-moved re-pass line naming its resume" "$out" \
  "lane-base-check: re-pass — L1 $PPPR head moved on the forge to $PP_HEAD77 past the lane's checkout ($L1H), no drain there — lane-launch $LRA/L1 --owner-command '<cmd>' --resume-run $PPA-L1"
check "PP10k … counted, the base compare not needed" "$(printf '%s\n' "$out" | tail -1)" "lane-base-check: 2 to re-pass"
out="$(PP_HM_STATUS=diverged PP_BEHIND77=0 bc "$RFA")"
check "PP10l a diverged head (a rewrite, a local commit) ⇒ not named; the base check as before" "$(printf '%s\n' "$out" | grep -c 'head moved' | tr -d ' '):$(printf '%s\n' "$out" | tail -1)" "0:lane-base-check: 0 to re-pass"
PPC2_SAVE="$(cat "$PPC2")"
printf '# Automate Run: %s\n\n## Status: paused\n\n## Queue\n- [ ] reqs/b.md\n\n## Current\n- item: reqs/b.md | status: escalated | pr: https://github.com/o/r/pull/78 | branch: feature/b\n- pause_reason: escalated\n- escalation_cause: check_pending | check: ci | run_id: null | attempt: null | sha: %s\n\n## Progress\n- t0 picked reqs/b.md\n' "$PPA-L2" "$L2H" > "$PPC2"
out="$(PP_HM_STATUS=ahead bc "$RFA")"
has "PP10m an escalated check_pending lane whose head moved on the forge ⇒ named (PR #1233's shape)" "$out" \
  "lane-base-check: re-pass — L2 https://github.com/o/r/pull/78 head moved on the forge to $PP_HEAD78 past the lane's checkout ($L2H), no drain there — lane-launch $LRA/L2 --owner-command '<cmd>' --resume-run $PPA-L2"
sed -i.bak 's/^- escalation_cause: check_pending /- escalation_cause: other /' "$PPC2" && rm -f "$PPC2.bak"
out="$(PP_HM_STATUS=ahead bc "$RFA")"
check "PP10n an escalated other lane ⇒ never named (the owner's), no unknown line for it" "$(printf '%s\n' "$out" | grep -c ' L2 ' | tr -d ' ')" "0"
printf '%s\n' "$PPC2_SAVE" > "$PPC2"
# PP10o the PR must read MERGEABLE, as ns_head_moved_due wants: a conflicting (or not-yet-computed) PR is not named,
# since its relaunch would only re-park; the base check runs as before
for m in CONFLICTING UNKNOWN; do
  out="$(PP_HM_STATUS=ahead PP_HM_MERGEABLE=$m PP_BEHIND77=0 bc "$RFA")"
  check "PP10o a head moved on the forge but mergeable $m ⇒ not named" "$(printf '%s\n' "$out" | grep -c 'head moved' | tr -d ' '):$(printf '%s\n' "$out" | tail -1)" "0:lane-base-check: 0 to re-pass"
done
# PP12 the record is idempotent and runs under the lane-table lock (two concurrent first creates cannot both record).
# PP12a the state a racing second create sees: the first already recorded the line and its Progress line, but its
# lane row is not in the table yet. The second create reads the line, writes nothing, and never reads the profile.
PPS=automate-2026-12-15-160000; RFS="$P/.supervisor/automate/$PPS.md"
pp_parent "$PPS" 2
sed -i.bak 's/^- parallel: 2$/- parallel: 2\
- wave_mode: off (source: profile)/' "$RFS" && rm -f "$RFS.bak"
printf -- '- 2026-12-15T00:00:01Z wave mode: off (source: profile) — each lane parks on its own PR and is merged on its own; no wave PR (lanes.md "Per-PR mode")\n' >> "$RFS"
: > "$PP_PROFILE_LOG"
out="$(PP_WAVE=on pp lane-create "$RFS" "$(tal_item 2)" 2 --parallel 2)"; rc=$?
check "PP12a a second create finding the line with an empty lane table ⇒ per_pr, ONE line, ONE Progress line, the profile not read" \
  "$rc:$(jq -c '.per_pr' "$T/work/primary-lanes/$PPS/L2/.supervisor/lane.json"):$(rc_lines "$RFS"):$(grep -c ' wave mode: off' "$RFS" | tr -d ' '):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" \
  "0:true:- wave_mode: off (source: profile)|:1:0"
# PP12b _lanes_wave_mode_record itself re-checks: called on a run that already holds the line it prints it, writes nothing
pp_record() { # <scripts dir> <runfile> — the record called directly, from a sourced automate-lanes.sh
  ( PP_WAVE=off LOOMWRIGHT_LANES_PROFILE="$T/pp/profile.sh" LOOMWRIGHT_LANES_HELPERS="$1/automate-helpers.sh"; export PP_WAVE LOOMWRIGHT_LANES_PROFILE LOOMWRIGHT_LANES_HELPERS
    . "$1/automate-lanes.sh" >/dev/null 2>&1 || exit 9; _lanes_wave_mode_record "$2" "$P" 2>/dev/null )
}
S0="$(cksum < "$RFS")"; : > "$PP_PROFILE_LOG"
out="$(pp_record "$SC" "$RFS")"
check "PP12b the record on a run already holding the line ⇒ prints off, the file byte-unchanged, the profile not read" \
  "$out:$([ "$(cksum < "$RFS")" = "$S0" ] && echo same):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" "off:same:0"
# PP12c mutation control: without the re-check the same call appends a second Progress line (PP12b is load-bearing)
MUTR="$T/pp/mut-record"; rm -rf "$MUTR"; cp -R "$SC" "$MUTR"
grep -v '^  v="$(_lanes_wave_mode "$rf")"; \[ -z "$v" \] || { echo "$v"; return 0; }$' "$SC/automate-lanes.d/wave-mode.sh" > "$MUTR/automate-lanes.d/wave-mode.sh"
if ! cmp -s "$MUTR/automate-lanes.d/wave-mode.sh" "$SC/automate-lanes.d/wave-mode.sh" && bash -n "$MUTR/automate-lanes.d/wave-mode.sh"; then
  pp_record "$MUTR" "$RFS" >/dev/null
  check "PP12c MUTATION CONTROL: the record without its re-check ⇒ a second wave mode Progress line" \
    "$(grep -c ' wave mode: off' "$RFS" | tr -d ' ')" 2
else bad "PP12c MUTATION CONTROL: the mutant did not change wave-mode.sh (or does not parse)"; fi
# PP12d the decision waits on the lane-table lock: a live holder (this test shell) ⇒ refused, nothing recorded
PPL=automate-2026-12-15-170000; RFL="$P/.supervisor/automate/$PPL.md"; TBL="$P/.supervisor/automate/$PPL.lanes"
pp_parent "$PPL" 2; L0="$(cksum < "$RFL")"; : > "$PP_PROFILE_LOG"
mkdir -p "$TBL.lock" && printf '%s %s\n' "$$" "$(env LC_ALL=C ps -o lstart= -p "$$" | tr -s ' ' | sed 's/^ //; s/ $//')" > "$TBL.lock/holder"
out="$(PP_WAVE=off LOOMWRIGHT_LANES_LOCK_WAIT_S=1 pp lane-create "$RFL" "$(tal_item 1)" 1 --parallel 2)"; rc=$?
rm -rf "$TBL.lock"
check "PP12d a held lane-table lock ⇒ lane-create refused (exit 1), the parent byte-unchanged, the profile not read" \
  "$rc:$([ "$(cksum < "$RFL")" = "$L0" ] && echo same):$(grep -c ' wave$' "$PP_PROFILE_LOG" | tr -d ' ')" "1:same:0"
has "PP12e … the refusal names the lock" "$out" "lane table lock busy (live holder)"
# PP11 mutation control: lane-park without the per_pr clause reads ready_for_release for the same lane (PP3 is load-bearing)
MUTP="$T/pp/mut"; rm -rf "$MUTP"; cp -R "$SC" "$MUTP"
sed -i.bak 's/(\.single_lane == true or \.per_pr == true)/.single_lane == true/' "$MUTP/automate-lanes.d/park-leaks.sh"
if ! cmp -s "$MUTP/automate-lanes.d/park-leaks.sh" "$SC/automate-lanes.d/park-leaks.sh"; then
  check "PP11 MUTATION CONTROL: lane-park without the per_pr clause ⇒ ready_for_release on the per_pr lane" \
    "$(bash "$MUTP/automate-lanes.sh" lane-park --root "$LRA/L1")" ready_for_release
else bad "PP11 MUTATION CONTROL: the mutant did not change park-leaks.sh"; fi

# PPM — the run's ONE merge setting reaches a lane that parks on its own PR (rolling-pool item 2): lane-create reads it
# per lane (_lanes_auto_merge) and records `auto_merge: true` in lane.json, which routes the lane's READY park through
# the trusted gate (automate-next-step.sh ns_lane_auto_merge). A wave lane never gets it; `merge: never` beats the flag.
pp_am() { jq -r 'if has("auto_merge") then .auto_merge else "absent" end' "$1/.supervisor/lane.json" 2>/dev/null; }
pp_flag_parent() { # <parent_id> <N> — as pp_parent, its Run Config carrying the owner's --auto-merge
  pp_parent "$1" "$2"
  awk '{ print } /^## Run Config$/ { print "- mode: auto-merge (source: flag) | limit: 5 | trust_unprotected: false (source: default)" }' \
    "$P/.supervisor/automate/$1.md" > "$T/pp/flag.tmp" && mv "$T/pp/flag.tmp" "$P/.supervisor/automate/$1.md"
}
PPM=automate-2026-12-17-100000; RFM="$P/.supervisor/automate/$PPM.md"; LRM="$T/work/primary-lanes/$PPM"
pp_parent "$PPM" 3
out="$(PP_WAVE=off PP_MERGE=auto pp lane-create "$RFM" "$(tal_item 1)" 1 --parallel 3)"; rc=$?
check "PPM1 per-PR lane + the profile's merge: auto ⇒ lane.json auto_merge: true, the create line says merge=auto" \
  "$rc:$(pp_am "$LRM/L1"):$(printf '%s' "$out" | grep -c ' wave=off merge=auto$' | tr -d ' ')" "0:true:1"
out="$(PP_WAVE=off PP_MERGE=ask pp lane-create "$RFM" "$(tal_item 2)" 2 --parallel 3)"; rc=$?
check "PPM2 the same run's next lane after the profile went back to merge: ask ⇒ no auto_merge (read per lane)" "$rc:$(pp_am "$LRM/L2")" "0:absent"
PPN=automate-2026-12-17-110000; RFN="$P/.supervisor/automate/$PPN.md"; LRN="$T/work/primary-lanes/$PPN"
pp_flag_parent "$PPN" 3
out="$(PP_WAVE=off PP_MERGE=ask pp lane-create "$RFN" "$(tal_item 1)" 1 --parallel 3)"; rc=$?
check "PPM3 per-PR lane, merge: ask, the run's own --auto-merge (mode … (source: flag)) ⇒ auto_merge: true" "$rc:$(pp_am "$LRN/L1")" "0:true"
out="$(PP_WAVE=off PP_MERGE=never pp lane-create "$RFN" "$(tal_item 2)" 2 --parallel 3)"; rc=$?
check "PPM4 the profile's merge: never beats the run's --auto-merge ⇒ no auto_merge" "$rc:$(pp_am "$LRN/L2")" "0:absent"
PPO=automate-2026-12-17-120000; RFO="$P/.supervisor/automate/$PPO.md"; LRO="$T/work/primary-lanes/$PPO"
pp_flag_parent "$PPO" 2
out="$(PP_WAVE=on PP_MERGE=auto pp lane-create "$RFO" "$(tal_item 1)" 1 --parallel 2)"; rc=$?
check "PPM5 a WAVE lane (wave: on) with merge: auto and --auto-merge ⇒ no auto_merge (its PR goes into the wave PR)" "$rc:$(pp_am "$LRO/L1")" "0:absent"
PPQ=automate-2026-12-17-130000; RFQ="$P/.supervisor/automate/$PPQ.md"; LRQ="$T/work/primary-lanes/$PPQ"
pp_parent "$PPQ" 1
out="$(PP_MERGE=auto pp lane-create "$RFQ" "$(tal_item 1)" 1 --parallel 1)"; rc=$?
check "PPM6 single-lane mode (--parallel 1) + merge: auto ⇒ single_lane and auto_merge: true" \
  "$rc:$(jq -c '[.single_lane, .auto_merge]' "$LRQ/L1/.supervisor/lane.json")" "0:[true,true]"
