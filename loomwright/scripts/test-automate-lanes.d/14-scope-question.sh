declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/14-scope-question.sh — sourced by test-automate-lanes.sh (after 08-scope-regate: it reuses the
# SG fixture — sg_wave / sg_lane / sg_fx1 / sg_fx5, $SGR / $SGL / $SGP / $SGRF / $SGT / $SGH — and its launch stub).
#
# SQ — a scope re-gate decision the coordinator cannot ask is the OWNER's question (run automate-2026-12-09-005520,
# 2026-12-10 13:23Z: L6's `lane-scope-check` printed `clear` + 2 `widening` paths, the headless coordinator asked
# nothing and re-armed lane-wait, and L6 sat held 15 min with no question a host could show or answer). The held lane
# is listed by `lane-status --inbox` (text and --json) with the question's real header (LP-SCOPE for a widening alone,
# AUT-OVERLAP for an overlap or an unreadable set), its labels and the lane; `lane-answer <lane> scope_hold` records the
# owner's label and applies the matching `lane-scope-decide` with that --gate. A clear hold with no widening is no
# owner decision (`scope_clear`, no options, no answer accepted).
#
# LH — a HELD answer is delivered while the coordinator waits (L6, 13:42Z: `lane-answer` printed HELD — load busy, the
# answer stayed answer_pending, and lane-wait counted answer_pending as live, so it never woke the coordinator).
# lane-wait now reports `deliver <lane> <id>` once admission would let the delivery through.
#
# LR — a lane HELD at launch is relaunched while the coordinator waits: lane-wait reports `relaunch <lane>` once
# admission (that lane's own hold, the memory trip, the one load read) would let its launch through.
echo "-- SQ. scope re-gate question for the owner; LH. held answer delivered while lane-wait runs; LR. HELD lane relaunched"
sq_env() { LOOMWRIGHT_LANES_HELPERS="$SGH" LOOMWRIGHT_LANES_SCOPE_LAUNCH="bash $SGR/launch.sh" LOOMWRIGHT_GH_BIN="$SGR/bin/gh" "$@"; }
sq_inbox() { sq_env bash "$S" lane-status "$SGRF" --inbox --json 2>/dev/null | jq -c '[.questions[] | select(.lane == "L2")]' 2>/dev/null; }
sq_ans() { printf '%s' "$1" | sq_env bash "$S" lane-answer "$SGL/L2" scope_hold "${@:2}" 2>&1; }
sq_lrf="$SGL/L2/.supervisor/automate/$SGPAR-L2.md"
SQ_WIDEN='
## Scope widening
- src/c/new.ts — the new module
- src/c/other.ts — its helper
- decision: pending-coordinator'
# sq_fx_widen — the L6 shape: clear against the sibling, two pending-coordinator widening paths
sq_fx_widen() { sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"'; printf '%s\n' "$SQ_WIDEN" >> "$SGL/L2/.supervisor/jobs/pending/L2.md"; : > "$SGR/launch.log"; }

# SQ1 — the held lane is the owner's LP-SCOPE question in the inbox
sq_fx_widen
j="$(sq_inbox)"
check "SQ1 --inbox --json: a clear hold with widening is ONE LP-SCOPE question for the lane (id scope_hold)" \
  "$(jq -c '[length, .[0].tool_use_id, .[0].header, .[0].options]' <<<"$j" 2>&1)" '[1,"scope_hold","LP-SCOPE",["Extend Touches","Revise plan","Stop"]]'
has "SQ1b … whose question names the widening paths" "$(jq -r '.[0].question' <<<"$j")" "src/c/new.ts, src/c/other.ts"
hasnt "SQ1c … and is not an instruction to the coordinator" "$(jq -r '.[0].question' <<<"$j")" "run lane-scope-check"
has "SQ1d the text view lists it under LP-SCOPE with its labels" "$(sq_env bash "$S" lane-status "$SGRF" --inbox 2>&1)" "options: Extend Touches | Revise plan | Stop"

# SQ2 — refusals write nothing
sq_before="$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")"
out="$(sq_ans '{"answers":{"0":"Serialize"}}' --owner-command "$OWN")"; rc=$?
check "SQ2 a label the question does not offer ⇒ refused exit 1, nothing written" \
  "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")|$(grep -c . "$SGR/launch.log" | tr -d ' ')" "1|$sq_before|0"
has "SQ2b … naming the label" "$out" '"Serialize" is not one of its options'
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}')"; rc=$?
check "SQ2c no owner command ⇒ BLOCKED exit 3, nothing written" \
  "$rc|$(printf '%s\n' "$out" | head -1)|$(cksum < "$sq_lrf")$(cksum < "$SGL/L2/.supervisor/jobs/pending/L2.md")" \
  "3|lane-answer: BLOCKED — L2 — no owner-invoked command — need the owner|$sq_before"

# SQ3 — Extend Touches ⇒ lane-scope-decide continue --gate LP-SCOPE: widening accepted, released, relaunched. Answered with
# --answer and --note-file, no stdin (events 112425 / 112428: a host gate refused the pipe and the here-string).
printf '%s' 'owner note' > "$T/sq3-note.txt"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --note-file "$T/sq3-note.txt" --owner-command "$OWN" --via studio --answered-by owner </dev/null 2>&1)"; rc=$?
has "SQ3n … the note is read from the file and named as not carried (a scope decision has no session)" "$out" "lane-answer: note not delivered"
if [ "$rc" = 0 ] && grep -qx -- '- pause_reason: null' "$sq_lrf" && grep -q ' scope re-gate released (continue)$' "$sq_lrf" \
   && grep -qx -- "- accepted: LP-SCOPE $(date -u +%Y-%m-%d)" "$SGL/L2/.supervisor/jobs/pending/L2.md" \
   && grep -qF "LAUNCH $SGL/L2 --continue --owner-command $OWN" "$SGR/launch.log"; then
  ok "SQ3 Extend Touches ⇒ continue --gate LP-SCOPE: widening accepted, the hold released, lane-launch --continue"
else bad "SQ3 Extend Touches" "rc=$rc out=[$out] launch=[$(cat "$SGR/launch.log")]"; fi
has "SQ3b the parent run file records the owner's answer, its gate and client" "$(cat "$SGRF")" "scope re-gate: L2 owner answered LP-SCOPE: Extend Touches (via studio)"
check "SQ3c … and the inbox no longer lists the lane" "$(sq_inbox)" "[]"
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN")"; rc=$?
check "SQ3d answering again (no longer held) ⇒ refused exit 1" "$rc|$(printf '%s\n' "$out" | grep -c 'refused' | tr -d ' ')" "1|1"

# SQ3m — a host's agent answering for the owner (Studio's Manager in auto mode, live run automate-2026-12-09-005520
# L20/L21/L22, 2026-12-16) is recorded as ITS answer, never "owner answered": the Manager later cited those lines back
# as the owner's own precedent. --via names the client; --answered-by names who chose.
sq_fx_widen
sq_before="$(cksum < "$sq_lrf")$(cksum < "$SGRF")"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by 'manager; rm' </dev/null 2>&1)"; rc=$?
check "SQ3m an answerer outside the allowed characters ⇒ refused exit 1, nothing written (never recorded as the owner)" \
  "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGRF")" "1|$sq_before"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by 'manager\auto' </dev/null 2>&1)"; rc=$?
check "SQ3m5 a backslash in the answerer ⇒ refused exit 1, nothing written" "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGRF")" "1|$sq_before"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by "$(printf 'a%.0s' $(seq 1 49))" </dev/null 2>&1)"; rc=$?
check "SQ3m6 an answerer over 48 characters ⇒ refused exit 1, nothing written" "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGRF")" "1|$sq_before"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by "_auto" </dev/null 2>&1)"; rc=$?
check "SQ3m7 an answerer not starting with a letter or digit ⇒ refused exit 1, nothing written, the message says so" "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGRF")|$(grep -c 'starting with a letter or digit' <<<"$out" | tr -d ' ')" "1|$sq_before|1"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by "" </dev/null 2>&1)"; rc=$?
check "SQ3m8 an empty answerer ⇒ refused exit 1, nothing written (never read as the owner)" "$rc|$(cksum < "$sq_lrf")$(cksum < "$SGRF")" "1|$sq_before"
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager --answered-by "manager, auto mode" </dev/null 2>&1)"; rc=$?
check "SQ3m2 --answered-by manager ⇒ decided as before (exit 0, released)" "$rc|$(grep -c ' scope re-gate released (continue)$' "$sq_lrf" | tr -d ' ')" "0|1"
has "SQ3m3 the parent run file names the answerer and the client" "$(cat "$SGRF")" "scope re-gate: L2 answered LP-SCOPE: Extend Touches (by manager, auto mode, via studio-manager)"
check "SQ3m4 … and no line reads it as the owner's" "$(grep -c 'owner answered LP-SCOPE: Extend Touches (via studio-manager)' "$SGRF" | tr -d ' ')" "0"
sq_fx_widen
out="$(sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --answer "Extend Touches" --owner-command "$OWN" --via studio-manager </dev/null 2>&1)"; rc=$?
check "SQ3m9 no --answered-by ⇒ decided as before, and the line claims no one" \
  "$rc|$(grep -c 'scope re-gate: L2 answered LP-SCOPE: Extend Touches (via studio-manager)' "$SGRF" | tr -d ' ')|$(grep -c 'owner answered LP-SCOPE: Extend Touches (via studio-manager)' "$SGRF" | tr -d ' ')" "0|1|0"

# SQ4 — Stop ⇒ drop --gate LP-SCOPE: the lane leaves, its Queue row is checked off # skipped:
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Stop"}}' --owner-command "$OWN")"; rc=$?
check "SQ4 Stop ⇒ drop --gate LP-SCOPE: the lane removed, the item checked off skipped" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(grep -c '^- \[x\] reqs/y.md.*# skipped:' "$SGRF" | tr -d ' ')" "0|removed|1"

# SQ5 — an overlap is AUT-OVERLAP, Serialize offered (one other lane) and mapped to --after that lane
sg_fx1; : > "$SGR/launch.log"
j="$(sq_inbox)"
check "SQ5 an overlap ⇒ AUT-OVERLAP with the catalog's labels" \
  "$(jq -c '[.[0].header, .[0].options]' <<<"$j" 2>&1)" '["AUT-OVERLAP",["Serialize","Continue in parallel","Defer to next wave","Revise"]]'
has "SQ5b … the question names the shared file and the other lane" "$(jq -r '.[0].question' <<<"$j")" "src/shared.ts with L1"
# SQ5g/h — what Continue in parallel costs is said honestly (run automate-2026-12-09-005520: a coordinator promised
# "regenerated at wave build" for a file wave-build never regenerated). A hand-written shared file: a conflict stops
# the wave build, and the question never promises regeneration.
q5="$(jq -r '.[0].question' <<<"$j")"
has "SQ5g a hand-written shared file ⇒ the question says a conflict there stops the wave build until the coordinator integrates it (or asks AUT-CONFLICT)" "$q5" \
  "Continue in parallel means a conflict in src/shared.ts (hand-written) stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot)."
hasnt "SQ5g2 … and never promises regeneration" "$q5" "regenerat"
# … the same file declared generated in the primary's .agent/generated-files.tsv ⇒ the regeneration is named
mkdir -p "$SGP/.agent"; printf '# generated\nsrc/shared.ts\tbash tools/gen.sh\n' > "$SGP/.agent/generated-files.tsv"
q5="$(sq_inbox | jq -r '.[0].question')"
has "SQ5h every shared file declared generated ⇒ the question says wave-build regenerates it" "$q5" \
  "Continue in parallel is safe for them: every shared file is generated (src/shared.ts), so wave-build regenerates it with its declared generator on the merged tree."
check "SQ5h2 … the labels are unchanged (the catalog's)" "$(sq_inbox | jq -c '.[0].options')" '["Serialize","Continue in parallel","Defer to next wave","Revise"]'
rm -rf "$SGP/.agent"
out="$(sq_ans '{"answers":{"0":"Serialize"}}' --owner-command "$OWN")"; rc=$?
if [ "$rc" = 0 ] && grep -q ' scope re-gate: scope_wait L1 (serialize)$' "$sq_lrf" && grep -qx -- '- pause_reason: scope_hold' "$sq_lrf"; then
  ok "SQ5c Serialize ⇒ serialize --after L1 --gate AUT-OVERLAP: scope_wait L1 recorded, still held"
else bad "SQ5c Serialize" "rc=$rc out=[$out]"; fi
check "SQ5d … the inbox now shows the wait, with no options (nothing to answer)" "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["scope_wait",[]]'
# SQW — a serialized lane is no owner question anywhere it is read (run automate-2026-12-09-005520, 2026-12-12: lane-status
# printed only `L9  scope_hold`, the coordinator re-gated it, lane-scope-check printed a drift and it asked the owner
# AUT-DRIFT — a phantom question — while the step was the serialize re-run once L8 read ready_for_release).
sqw_json() { sq_env bash "$S" lane-status "$SGRF" --json 2>/dev/null | jq -c '.lanes[] | select(.lane == "L2")'; }
has "SQW1 the inbox row says there is no owner question, and when the coordinator re-runs the serialize" \
  "$(sq_inbox | jq -r '.[0].question')" "L2 waits for L1 (Serialize): no owner question — the coordinator re-runs lane-scope-decide L2 serialize --after L1 --gate AUT-OVERLAP --owner-command <cmd> once L1 reads ready_for_release or closes out"
check "SQW2 lane-status --json carries scope_wait {after, ready:false} for the waiting lane" "$(sqw_json | jq -c '.scope_wait')" '{"after":"L1","ready":false}'
has "SQW2b … and its reason is the same sentence" "$(sqw_json | jq -r '.reason')" "L2 waits for L1 (Serialize): no owner question"
has "SQW3 the plain lane-status line names the wait, not a bare scope_hold" "$(sq_env bash "$S" lane-status "$SGRF" 2>&1 | grep '^L2 ')" "L2  scope_hold (waits for L1 after Serialize, no owner question: re-run the serialize once L1 reads ready_for_release or closes out)  item="
has "SQW4 lane-scope-check's first line on a waiting lane is the wait" "$(sq_env bash "$S" lane-scope-check "$SGL/L2" 2>&1 | head -1)" "waiting — L2 waits for L1 (Serialize): no owner question"
sed -i.bak 's#^- item: reqs/x.md | status: running | pr: null#- item: reqs/x.md | status: ready_for_release | pr: https://github.com/o/r/pull/7#; s/^- pause_reason: null/- pause_reason: ready_for_release/' "$SGL/L1/.supervisor/automate/$SGPAR-L1.md"
has "SQW5 once L1 reads ready_for_release, the row says to re-run the serialize now" "$(sq_inbox | jq -r '.[0].question')" \
  "L2 waits for L1 (Serialize) and L1 now reads ready_for_release: no owner question — the coordinator re-runs lane-scope-decide L2 serialize --after L1 --gate AUT-OVERLAP --owner-command <cmd> now"
check "SQW5b … lane-status --json reads ready:true" "$(sqw_json | jq -c '.scope_wait')" '{"after":"L1","ready":true}'
has "SQW5c … lane-scope-check's first line says now" "$(sq_env bash "$S" lane-scope-check "$SGL/L2" 2>&1 | head -1)" "and L1 now reads ready_for_release: no owner question"
has "SQW5d … and the plain line says now" "$(sq_env bash "$S" lane-status "$SGRF" 2>&1 | grep '^L2 ')" "waits for L1 after Serialize, no owner question: re-run the serialize now)"
sed -i.bak 's#status: ready_for_release | pr:#status: done | pr:#; s/^- pause_reason: ready_for_release/- pause_reason: null/' "$SGL/L1/.supervisor/automate/$SGPAR-L1.md"
check "SQW5e L1 closed out (status done, no park) still reads ready — never a wait that cannot end" "$(sqw_json | jq -c '.scope_wait')" '{"after":"L1","ready":true}'
sed -i.bak 's/^- pause_reason: null/- pause_reason: awaiting_go/' "$SGL/L1/.supervisor/automate/$SGPAR-L1.md"
check "SQW5f L1 closed out awaiting_go reads ready" "$(sqw_json | jq -c '.scope_wait')" '{"after":"L1","ready":true}'
out="$(sq_env bash "$S" lane-scope-decide "$SGL/L2" serialize --after L1 --gate AUT-OVERLAP --owner-command "$OWN" 2>&1)"
has "SQW5g lane-scope-decide takes the closed-out L1 like a merged one: past the state gate to L1's PR head (the stub gh has none)" "$out" "L1's PR #7 head unreadable"
out="$(sq_ans '{"answers":{"0":"Revise"}}' --owner-command "$OWN")"; rc=$?
check "SQW6 lane-answer still refuses an answer for the waiting lane (exit 1, still held)" "$rc|$(grep -c '^- pause_reason: scope_hold' "$sq_lrf" | tr -d ' ')" "1|1"
sg_fx1
check "SQW7 an undecided held lane carries scope_wait null" "$(sqw_json | jq -c '.scope_wait')" "null"
sg_fx1; : > "$SGR/launch.log"
out="$(sq_ans '{"answers":{"0":"Continue in parallel"}}' --owner-command "$OWN")"; rc=$?
has "SQ5e Continue in parallel ⇒ continue --gate AUT-OVERLAP (the parent line names the shared files)" "$rc|$(cat "$SGRF")" "scope re-gate: L2 continue in parallel — shares src/shared.ts with L1"
sg_fx1
out="$(sq_ans '{"answers":{"0":"Defer to next wave"}}' --owner-command "$OWN")"; rc=$?
check "SQ5f Defer to next wave ⇒ defer --gate AUT-OVERLAP: removed, table state abandoned, Queue row left open" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(awk -F'\t' '$1 == "L2" { s = $8 } END { print s }' "$SGT")|$(grep -c '^- \[ \] reqs/y.md' "$SGRF" | tr -d ' ')" "0|removed|abandoned|1"

# SQ6 — an unreadable set is AUT-OVERLAP with no lane to serialize after (Serialize not offered)
sg_fx5
check "SQ6 unreadable (no saved brief) ⇒ AUT-OVERLAP without Serialize" \
  "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["AUT-OVERLAP",["Continue in parallel","Defer to next wave","Revise"]]'
q6="$(sq_inbox | jq -r '.[0].question')"
has "SQ6b … whose question says a conflict in what cannot be compared stops the wave build (never generated-only)" "$q6" \
  "Continue in parallel means a conflict in what cannot be compared stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot)."
hasnt "SQ6c … and never promises regeneration" "$q6" "regenerates"
# SQ6d — an unreadable set whose KNOWN shared files are all declared generated: still never "safe" (what cannot be
# compared might be anything), but the known generated file is named as regenerated (the note read directly)
mkdir -p "$T/sq6d/.agent"; printf 'gen.json\tbash tools/gen.sh\n' > "$T/sq6d/.agent/generated-files.tsv"
q6d="$(bash -c '. "$1"; LN_PRIMARY="$2"; SG_KIND=unreadable; SG_FILES="gen.json"; _lanes_sg_parallel_note' _ "$S" "$T/sq6d" 2>&1)"
check "SQ6d unreadable + known shared files all generated ⇒ the stop is still said, and the generated file is named as regenerated" "$q6d" \
  "Continue in parallel means a conflict in what cannot be compared stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot) — the shared files it does know of (gen.json) are generated and regenerated at wave build."
hasnt "SQ6d2 … never the generated-only 'safe' sentence" "$q6d" "is safe for them"
rm -rf "$T/sq6d"

# SQ6m — run automate-2026-12-09-005520 card #154: a lane that shares files with TWO other lanes is AUT-OVERLAP with no
# Serialize (it waits for one lane only), and that option set is exactly the catalog's non-`?` core — the set a host
# checking the card against `lane-policy.sh catalog` accepts (Serialize is `?`).
# L3 is a second lane on reqs/x.md (the SG origin's requirement files are x and y; the check reads each lane's own
# Touches from its item) whose saved brief shares src/shared.ts too.
sg_fx1; sg_lane 3 reqs/x.md "$SG_B1" null
printf 'L3\t%s\treqs/x.md\t%s-L3\t-\t-\t-\trunning\t-\t-\n' "$SGL/L3" "$SGPAR" >> "$SGT"
check "SQ6m0 fixture: lane-scope-check finds the shared file with BOTH other lanes" \
  "$(sq_env bash "$S" lane-scope-check "$SGL/L2" 2>&1)" "overlap — src/shared.ts shared with L1 (saved brief), L3 (saved brief)"
j="$(sq_inbox)"
sq6m_core="$(bash "$HERE/lane-policy.sh" catalog 2>/dev/null | awk -F'\t' '$1 == "AUT-OVERLAP" { print $3 }' \
  | jq -Rc 'split("|") | map(select(endswith("?") | not) | sub("!$"; ""))')"
check "SQ6m two other lanes share files ⇒ AUT-OVERLAP without Serialize, naming both lanes" \
  "$(jq -c '[.[0].header, .[0].options]' <<<"$j" 2>&1)|$(jq -r '.[0].question' <<<"$j" | grep -o 'with L1, L3')" \
  '["AUT-OVERLAP",["Continue in parallel","Defer to next wave","Revise"]]|with L1, L3'
check "SQ6m2 … whose options are exactly the catalog's AUT-OVERLAP core (its labels without ?)" \
  "$(jq -c '.[0].options' <<<"$j")" "$sq6m_core"
rm -rf "$SGL/L3"

# SQP — per-PR mode (run automate-2026-12-17-202218, LW 18.28.0: `- wave_mode: off (source: profile)`, so each lane
# parks on its own PR and there is no wave build). L3 and L1 shared selvedge/README.md, and both AUT-OVERLAP questions
# said a conflict there "stops the wave build until the coordinator integrates it" and offered to defer "to the next
# wave". In per-PR mode the real cost is that whichever PR merges second is behind the base, and a conflict there parks
# that lane escalated (the lane-base-check re-pass). The question is chosen from the run's recorded wave_mode; the labels
# stay the catalog's (lane-answer validates them and a host answers by them).
sqp_fx() { sg_wave; sg_lane 1 reqs/x.md '  - "src/a/one.ts"
  - "selvedge/README.md"' null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"
  - "selvedge/README.md"'
  awk '{ print } /^- parallel: 2$/ { print "- wave_mode: off (source: profile)" }' "$SGRF" > "$SGRF.t" && mv "$SGRF.t" "$SGRF"; }
sqp_fx
j="$(sq_inbox)"; qp="$(jq -r '.[0].question' <<<"$j")"
check "SQP1 per-PR mode: the AUT-OVERLAP question says what a parallel run costs on its own PRs (not the wave build)" "$qp" \
  "L2 (reqs/y.md) shares selvedge/README.md with L1 running beside it. Continue in parallel means each lane opens its own PR changing selvedge/README.md: once one merges, the other is behind the base, and a conflict there parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them, and no shared file is regenerated). Serialize after L1 (wait for its PR, then take its head first), continue in parallel, defer it (it leaves the running lanes and is planned again when a lane frees), or revise the plan to keep off the shared files?"
hasnt "SQP1b … never names a wave build that does not exist" "$qp" "stops the wave build"
hasnt "SQP1c … nor a next wave" "$qp" "next wave"
hasnt "SQP1d … nor this wave" "$qp" "in this wave"
check "SQP2 … its labels are unchanged (the catalog's, lane-answer validates them)" "$(jq -c '[.[0].header, .[0].options]' <<<"$j")" \
  '["AUT-OVERLAP",["Serialize","Continue in parallel","Defer to next wave","Revise"]]'
# SQP3 — a declared generated file is no exception in per-PR mode: nothing regenerates it on a base re-pass
mkdir -p "$SGP/.agent"; printf 'selvedge/README.md\tbash tools/gen.sh\n' > "$SGP/.agent/generated-files.tsv"
qp="$(sq_inbox | jq -r '.[0].question')"
has "SQP3 per-PR mode + every shared file declared generated ⇒ still the per-PR conflict sentence" "$qp" "a conflict there parks that lane escalated for you to resolve on its PR branch"
hasnt "SQP3b … never the wave-build 'safe' sentence" "$qp" "is safe for them"
rm -rf "$SGP/.agent"
# SQP4 — an unreadable set in per-PR mode (L2 with no saved brief): the per-PR sentence for what cannot be compared
sqp_fx; sg_lane 2 reqs/y.md -
qp="$(sq_inbox | jq -r '.[0].question')"
has "SQP4 per-PR mode, an unreadable set ⇒ compared with the other running lanes, and the per-PR cost" "$qp" \
  "cannot be compared with the other running lanes:"
has "SQP4b … whose cost is a conflict parking that lane, not a wave-build stop" "$qp" \
  "Continue in parallel means each lane opens its own PR: once one merges, the other is behind the base, and a conflict in what cannot be compared parks that lane escalated for you to resolve on its PR branch (per-PR mode: no wave build integrates them)."
# SQP5 — the same lanes in wave mode (no wave_mode line) keep the wave question, byte for byte as SQ5g pins it
sg_wave; sg_lane 1 reqs/x.md '  - "src/a/one.ts"
  - "selvedge/README.md"' null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"
  - "selvedge/README.md"'
qp="$(sq_inbox | jq -r '.[0].question')"
has "SQP5 wave mode: the same overlap still says a conflict stops the wave build, in this wave, deferred to the next wave" "$qp" \
  "shares selvedge/README.md with L1 in this wave. Continue in parallel means a conflict in selvedge/README.md (hand-written) stops the wave build"
has "SQP5b … and offers the next wave" "$qp" "defer to the next wave, or revise"

# SQ7 — a clear hold with no widening is no owner decision
sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"'
check "SQ7 clear, no widening ⇒ scope_clear, no options" "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["scope_clear",[]]'
out="$(sq_ans '{"answers":{"0":"Continue"}}' --owner-command "$OWN")"; rc=$?
check "SQ7b … and lane-answer refuses it (exit 1), still held" "$rc|$(grep -c '^- pause_reason: scope_hold' "$sq_lrf" | tr -d ' ')" "1|1"

# LH — lane-wait wakes the coordinator to deliver a HELD answer once load allows
sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"' null
awk -F'\t' -v OFS='\t' '$1 == "L1" { $8 = "removed" } $1 == "L2" { $8 = "held_for_load"; $10 = "load busy" } { print }' "$SGT" > "$SGT.t" && mv "$SGT.t" "$SGT"
mkdir -p "$SGL/L2/.supervisor/inbox/questions" "$SGL/L2/.supervisor/inbox/answers"
printf '{"id":"toolu_lh1","asked_at":"2026-11-04T10:10:00Z","questions":[{"question":"Ship it?","header":"Ship","options":[{"label":"Yes"},{"label":"No"}]}]}\n' \
  > "$SGL/L2/.supervisor/inbox/questions/toolu_lh1.json"
printf '{"type":"result","subtype":"success","stop_reason":"tool_deferred","session_id":"sess-lh","deferred_tool_use":{"id":"toolu_lh1"}}\n' > "$SGL/L2.stream.log"
printf '{"schema_version":1,"lane":"L2","tool_use_id":"toolu_lh1","answers":{"0":"Yes"},"note":null,"via":"cli","held_at":"2026-11-04T10:11:00Z"}\n' \
  > "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json"
printf 'question L2 toolu_lh1\n' > "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"   # the question itself was relayed already
check "LH0 fixture: the lane reads answer_pending" \
  "$(sq_env bash "$S" lane-status "$SGRF" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L2") | .state')" answer_pending
out="$(STUB_LOAD=overloaded sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"; rc=$?
check "LH1 load still holds the delivery ⇒ lane-wait keeps waiting (timeout, nothing reported)" "$rc|$out" "0|lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 5 2>&1)"; rc=$?
has "LH2 load allows ⇒ lane-wait reports the held answer as deliverable" "$rc|$out" "0|lane-wait: deliver L2 toolu_lh1 — "
has "LH2b … naming the delivery command" "$out" "lane-answer $SGL/L2 --deliver-pending --owner-command"
has "LH2c … and a deliver hint line" "$(printf '%s\n' "$out" | tail -1)" "lane-wait: deliver — "
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"
check "LH3 reported once: the next watcher, nothing changed, times out" "$out" "lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=overloaded sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 2 2>&1)"
out="$(STUB_LOAD=ok sq_env bash "$S" lane-wait "$SGRF" --interval 1 --timeout 5 2>&1)"
has "LH4 a delivery held again (load busy in between) is reported again once load allows" "$out" "lane-wait: deliver L2 toolu_lh1 — "
rm -f "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json" "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"

# LR — lane-wait wakes the coordinator to relaunch a lane HELD at launch once admission allows (run
# automate-2026-12-09-005520, 2026-12-13: L10 read held_for_load "load busy" 80+ min after its scope re-gate relaunch,
# load ~5 on 12 cores, while the coordinator sat in lane-wait — held_for_load is live and nothing reported it).
# lr_fx <L1 state> <L1 session> <L1 last launch> — L2 held_for_load (session sess-lr, no question, no held answer).
lr_fx() {
  sg_wave; sg_lane 1 reqs/x.md "$SG_B1" null; sg_lane 2 reqs/y.md '  - "src/b/two.ts"' null
  rm -f "$SGL/L2.stream.log" "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"
  awk -F'\t' -v OFS='\t' -v s1="$1" -v i1="$2" -v t1="$3" '$1 == "L1" { $8 = s1; $7 = i1; $9 = t1; if (s1 == "held_for_load") $10 = "load busy" }
    $1 == "L2" { $8 = "held_for_load"; $7 = "sess-lr"; $10 = "load busy" } { print }' "$SGT" > "$SGT.t" && mv "$SGT.t" "$SGT"
}
lr_wait() { sq_env bash "${LR_S:-$S}" lane-wait "$SGRF" --interval 1 --timeout "$1" 2>&1; }
LR_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
lr_fx removed - "$LR_NOW"
check "LR0 fixture: the lane reads held_for_load (no question, no held answer)" \
  "$(sq_env bash "$S" lane-status "$SGRF" --json 2>/dev/null | jq -r '.lanes[] | select(.lane == "L2") | .state')" held_for_load
out="$(STUB_LOAD=busy LOOMWRIGHT_LANE_RECHECK_S=60 lr_wait 2)"; rc=$?
check "LR1 busy and a wave lane launched within 60s ⇒ admission still holds: no relaunch (timeout)" "$rc|$out" "0|lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=overloaded lr_wait 2)"
check "LR1b overloaded ⇒ no relaunch either" "$out" "lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=ok lr_wait 5)"; rc=$?
has "LR2 load ok ⇒ lane-wait reports the HELD lane for relaunch" "$rc|$out" "0|lane-wait: relaunch L2 — "
has "LR2b … naming its lane-launch, --continue for a lane with a recorded session" "$out" \
  "lane-launch $SGL/L2 --continue --owner-command '<cmd>'"
has "LR2c … and a relaunch hint line" "$(printf '%s\n' "$out" | tail -1)" "lane-wait: relaunch — admission allows each HELD lane above now"
check "LR2d … one event: no state line for the held lane" "$(printf '%s\n' "$out" | grep -c '^lane-wait: state ' | tr -d ' ')" 0
out="$(STUB_LOAD=ok lr_wait 2)"
check "LR3 reported once: the next watcher, nothing changed, times out" "$out" "lane-wait: timeout after 2s — nothing new"
out="$(STUB_LOAD=overloaded lr_wait 2)"
out="$(STUB_LOAD=ok lr_wait 5)"
has "LR4 a launch HELD again (admission held in between) is reported again once admission allows" "$out" "lane-wait: relaunch L2 — "
lr_fx removed - 2026-11-04T10:00:00Z
out="$(STUB_LOAD=busy LOOMWRIGHT_LANE_RECHECK_S=60 lr_wait 5)"
has "LR5 busy with no wave launch in the last 60s ⇒ admission passes: relaunch" "$out" "lane-wait: relaunch L2 — "
# LR6 — the owner hold is per lane: L2 held by the owner is never reported, and does not silence L1 (also HELD at its
# first launch, no session ⇒ the plain launch)
printf '%s\n' '#!/usr/bin/env bash' '[ "$1" = check ] && [ "${4:-}" = L2 ] && echo "hold: owner since 2026-12-13T07:00:00Z"' 'exit 0' > "$T/lr-hold.sh"
lr_fx held_for_load - -
out="$(LOOMWRIGHT_HOLD_CMD="$T/lr-hold.sh" STUB_LOAD=ok lr_wait 5)"
has "LR6 a lane the owner did not hold is reported beside an owner-held one" "$out" "lane-wait: relaunch L1 — "
hasnt "LR6b … the owner-held lane is not" "$out" "relaunch L2"
has "LR6c … a lane with no recorded session is named the plain launch" "$out" "lane-launch $SGL/L1 --owner-command '<cmd>'"
hasnt "LR6d … never --continue (it has no session to continue)" "$out" "$SGL/L1 --continue"
# LR7 — one machine-load read per poll for admission, however many lanes it covers (lane-status --json reads it once
# more for its machine line): two HELD lanes and one held answer, one poll that reports
printf '{"schema_version":1,"lane":"L2","tool_use_id":"toolu_lr7","answers":{"0":"Yes"},"note":null,"via":"cli","held_at":"2026-11-04T10:11:00Z"}\n' \
  > "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json"
mkdir -p "$SGL/L2/.supervisor/inbox/questions"
printf '{"id":"toolu_lr7","asked_at":"2026-11-04T10:10:00Z","questions":[{"question":"Ship it?","header":"Ship","options":[{"label":"Yes"},{"label":"No"}]}]}\n' \
  > "$SGL/L2/.supervisor/inbox/questions/toolu_lr7.json"
printf 'question L2 toolu_lr7\n' > "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"
sg_lane 3 reqs/z.md - null; printf 'L3\t%s\treqs/z.md\t%s-L3\t-\t-\t-\theld_for_load\t-\tload busy\n' "$SGL/L3" "$SGPAR" >> "$SGT"
printf '%s\n' '#!/usr/bin/env bash' 'echo x >> "$LR_LOAD_LOG"; printf '"'"'{"load1":1,"cpus":8,"state":"ok"}\n'"'" > "$T/lr-load.sh"
export LR_LOAD_LOG="$T/lr-load.log"; : > "$LR_LOAD_LOG"
out="$(LOOMWRIGHT_MACHINE_LOAD_CMD="$T/lr-load.sh" lr_wait 5)"
has "LR7 a held answer and two HELD lanes are reported in one poll: deliver" "$out" "lane-wait: deliver L2 toolu_lr7 — "
has "LR7b … and relaunch L1" "$out" "lane-wait: relaunch L1 — "
has "LR7c … and relaunch L3" "$out" "lane-wait: relaunch L3 — "
check "LR7d … with ONE admission load read (the other is lane-status's machine line)" "$(wc -l < "$LR_LOAD_LOG" | tr -d ' ')" 2
rm -rf "$SGL/L3" "$SGL/L2/.supervisor/inbox" "$SGP/.supervisor/automate/$SGPAR.L2.answer-pending.json"
# LR8 — mutation control: the bundle with held lanes dropped from the relaunch read never reports LR2's lane
sed 's/select(.state == "held_for_load") | \[.lane, .path, (.session_id \/\/ "")\]/select(false) | [.lane, .path, (.session_id \/\/ "")]/' "$SB" > "$MUT/lanes-lr.sh"
if ! cmp -s "$SB" "$MUT/lanes-lr.sh" && bash -n "$MUT/lanes-lr.sh"; then
  lr_fx removed - 2026-11-04T10:00:00Z
  out="$(LR_S="$MUT/lanes-lr.sh" STUB_LOAD=ok lr_wait 2)"
  check "LR8 mutation control: without the held-lane read lane-wait never wakes for L2 (the L10 bug)" "$out" "lane-wait: timeout after 2s — nothing new"
else bad "LR8 relaunch mutant not built"; fi
rm -f "$MUT/lanes-lr.sh" "$T/lr-hold.sh" "$T/lr-load.sh" "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"

# LW — lane-wait relaunches a HELD lane itself, through the resumer, instead of waking a coordinator (run
# automate-2026-12-09-005520, 2026-12-15: four `relaunch L20` exits, five coordinator wakes, ~$5.0, L20 never launched —
# a host-woken coordinator gets `/automate --resume` alone, reads lane-status's reason from the HOLD, and has no owner
# command). The suite runs disarmed (LOOMWRIGHT_AUTO_RESUME_ARM=0: LR above is the event path); LW arms it with a stub
# resumer that records its argv and its process group, and answers STUB_RES_OUT.
printf '%s\n' '#!/usr/bin/env bash' \
  'printf '"'"'%s|pid=%s|pgid=%s\n'"'"' "$*" "$$" "$(ps -o pgid= -p $$ | tr -d '"'"' '"'"')" >> "$LW_RES_LOG"' \
  'echo "${STUB_RES_OUT:-auto-resume: load_cleared — L2 continue (exit 0) — L2 was held_for_load and admission allows it now}"' > "$T/lw-res.sh"
chmod +x "$T/lw-res.sh"; export LW_RES_LOG="$T/lw-res.log"
lw_wait() { LOOMWRIGHT_AUTO_RESUME_ARM=1 LOOMWRIGHT_LANES_WAIT_RESUMER="$T/lw-res.sh" STUB_LOAD="${LW_LOAD:-ok}" lr_wait "$1"; }
lr_fx removed - 2026-11-04T10:00:00Z; : > "$LW_RES_LOG"
out="$(lw_wait 3)"; rc=$?
check "LW1 armed, admission allows ⇒ lane-wait relaunches the lane itself and keeps watching (no event, no exit)" \
  "$rc|$out" "0|lane-wait: timeout after 3s — nothing new"
check "LW1b … through the resumer's load_cleared trigger for that lane" \
  "$(head -n 1 "$LW_RES_LOG" | cut -d'|' -f1)" "fire $SGRF --trigger load_cleared --lane L2"
check "LW1c … and records no relaunch key (nothing was reported)" \
  "$(cat "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen" 2>/dev/null | grep -c '^relaunch ' | tr -d ' ')" 0
lw_pg="$(head -n 1 "$LW_RES_LOG" | sed -n 's/.*|pid=\([0-9]*\)|pgid=\([0-9]*\)$/\1 \2/p')"
check "LW1d … the resumer leads its OWN process group (a host killing the watcher's group kills no lane it started)" \
  "$(set -- $lw_pg; [ -n "${1:-}" ] && [ "$1" = "${2:-}" ] && [ "$2" != "$(ps -o pgid= -p $$ | tr -d ' ')" ] && echo own)" own
: > "$LW_RES_LOG"
out="$(LW_LOAD=overloaded lw_wait 2)"
check "LW2 admission holds ⇒ nothing is tried and nothing reported" "$out|$(grep -c . "$LW_RES_LOG" | tr -d ' ')" \
  "lane-wait: timeout after 2s — nothing new|0"
out="$(STUB_RES_OUT="auto-resume: load_cleared — L2 continue (exit 4) — HELD again, kept held_for_load" LOOMWRIGHT_LANES_WAIT_RELAUNCH_BACKOFF_S=60 lw_wait 4)"
check "LW3 a relaunch HELD again is a non-event: no line, no exit before the timeout" "$out" "lane-wait: timeout after 4s — nothing new"
check "LW3b … and it is tried ONCE in the backoff window, not at every poll a load dip allows" "$(grep -c . "$LW_RES_LOG" | tr -d ' ')" 1
# LW4 — the backoff doubles per re-hold, capped at 16x the base, and a launch clears it (the function itself, sourced)
lw_bo="$( . "$S"; export LOOMWRIGHT_AUTO_RESUME_ARM=1 LOOMWRIGHT_LANES_WAIT_RESUMER="$T/lw-res.sh" LOOMWRIGHT_LANES_WAIT_RELAUNCH_BACKOFF_S=10
  export STUB_RES_OUT="auto-resume: load_cleared — L2 continue (exit 4) — HELD again"; row="relaunch L2$(printf '\t')relaunch L2 — x"
  r=""; for i in 1 2 3; do _lanes_wait_relaunch "$SGRF" <<<"$row"; r="$r$(awk '$1 == "L2" { print $3 }' <<<"$_LANES_WAIT_BACKOFF") "
    _LANES_WAIT_BACKOFF="$(awk '$1 == "L2" { $2 = 0 } { print }' <<<"$_LANES_WAIT_BACKOFF")"; done
  _LANES_WAIT_BACKOFF="L2 0 150"; _lanes_wait_relaunch "$SGRF" <<<"$row"; r="$r$(awk '$1 == "L2" { print $3 }' <<<"$_LANES_WAIT_BACKOFF") "
  _LANES_WAIT_BACKOFF="L2 0 40"; _lanes_wait_relaunch "$SGRF" <<<"$row"; r="$r$(awk '$1 == "L2" { print $3 }' <<<"$_LANES_WAIT_BACKOFF") "
  export STUB_RES_OUT="auto-resume: load_cleared — L2 continue (exit 0) — launched"; _LANES_WAIT_BACKOFF="L2 0 80"; _lanes_wait_relaunch "$SGRF" <<<"$row"
  printf '%s|%s|%s' "$r" "$(awk '$1 == "L2"' <<<"$_LANES_WAIT_BACKOFF" | grep -c . | tr -d ' ')" "$(printf '%s' "$_LANES_WAIT_KEPT" | grep -c . | tr -d ' ')" )"
check "LW4 backoff 10 ⇒ 20 ⇒ 40 per re-hold, capped at 160 (16x), cleared by a launch, never reported" "$lw_bo" "10 20 40 160 80 |0|0"
: > "$LW_RES_LOG"
out="$(STUB_RES_OUT="auto-resume: held — the owner stopped auto-resume for this run (auto_resume: off)" lw_wait 5)"
has "LW5 the owner stopped auto-resume ⇒ the relaunch is reported (their own session relaunches it)" "$out" "lane-wait: relaunch L2 — "
has "LW5b … with a hint that names the owner's own session, never a placeholder for a host-woken one" "$(printf '%s\n' "$out" | tail -1)" \
  "lane-wait does not relaunch it itself (auto-resume is off for this run, or LOOMWRIGHT_AUTO_RESUME_ARM=0)"
rm -f "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"; : > "$LW_RES_LOG"
out="$(STUB_RES_OUT="auto-resume: held — claimed by pid 4242 (wave_closed, since 2026-12-15T00:00:00Z)" LOOMWRIGHT_LANES_WAIT_RELAUNCH_BACKOFF_S=60 lw_wait 3)"
check "LW6 a busy resumer claim is quiet and backs off too (the next try comes later; nothing woken)" \
  "$out|$(grep -c . "$LW_RES_LOG" | tr -d ' ')" "lane-wait: timeout after 3s — nothing new|1"
# LW8 — a `relaunch <lane>` key already in the seen ledger (the live run's, from the event era: it kept L20 from being
# offered again for 7.5h) does not stop the relaunch — a relaunch never goes through the ledger
lr_fx removed - 2026-11-04T10:00:00Z; : > "$LW_RES_LOG"; printf 'relaunch L2\n' > "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"
out="$(lw_wait 3)"
check "LW8 a seen relaunch key from before never suppresses the relaunch (the resumer is still called)" \
  "$out|$([ "$(grep -c 'load_cleared --lane L2' "$LW_RES_LOG" | tr -d ' ')" -ge 1 ] && echo called)" "lane-wait: timeout after 3s — nothing new|called"
# LW7 — mutation control: the bundle without the relaunch hand-off, armed, exits on the relaunch line (the L20 wake)
sed 's/^      _lanes_wait_relaunch "\$rf" <<<"\$cur"; cur="\$_LANES_WAIT_KEPT"$/      :/' "$SB" > "$MUT/lanes-lw.sh"
if ! cmp -s "$SB" "$MUT/lanes-lw.sh" && bash -n "$MUT/lanes-lw.sh"; then
  rm -f "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"
  out="$(LR_S="$MUT/lanes-lw.sh" lw_wait 3)"
  has "LW7 mutation control: without the hand-off an armed lane-wait exits on relaunch L2 (a coordinator wake)" "$out" "lane-wait: relaunch L2 — "
else bad "LW7 relaunch hand-off mutant not built"; fi
rm -f "$MUT/lanes-lw.sh" "$T/lw-res.sh" "$LW_RES_LOG" "$SGP/.supervisor/automate/$SGPAR.lane-wait-seen"

# SQ8 — the labels the builder offers (and maps) are lane-policy.sh catalog's for the two gates
check "SQ8 LP-SCOPE / AUT-OVERLAP labels equal the catalog's" \
  "$(bash "$HERE/lane-policy.sh" catalog 2>/dev/null | awk -F'\t' '$1 == "LP-SCOPE" || $1 == "AUT-OVERLAP" { print $1 "=" $3 }' | sort | tr '\n' ' ')" \
  "AUT-OVERLAP=Serialize?|Continue in parallel|Defer to next wave|Revise LP-SCOPE=Extend Touches|Revise plan|Stop "

# SQ9 — --without-gate-optout on a scope answer reaches the relaunch (it was accepted and dropped)
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN" --without-gate-optout)"; rc=$?
has "SQ9 a scope answer's --without-gate-optout is passed to lane-launch --continue" "$rc|$(cat "$SGR/launch.log")" \
  "0|LAUNCH $SGL/L2 --continue --owner-command $OWN --without-gate-optout"
sq_fx_widen
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN")"
hasnt "SQ9b … and never without it" "$(cat "$SGR/launch.log")" "--without-gate-optout"

# SQD — the AUT-DRIFT question on the same inbox row and answer verb (the merge of the owner scope question with the
# held-lane requirement drift gate): a requirement that changed is ONE AUT-DRIFT question whose labels are the
# catalog's, and `lane-answer <lane> scope_hold` maps them to `lane-scope-decide … --gate AUT-DRIFT` — so the owner's
# Continue anyway takes effect (the superseded pair recorded, the lane relaunched, the pair then read `accepted`).
# Reuses 08's SR fixture: sg_meta / sg_fx4 / sg_fx1 / sr_hold / sr_rf / $SGV_y / $SGV_y2 / $SGR/y2.md.
# SQD1 — a plain save-time hold whose requirement changed since the save: the full check reads the drift
sg_meta "$SGR/y2.md"; sg_fx4; : > "$SGR/launch.log"
j="$(sq_inbox)"
check "SQD1 a plain hold whose requirement drifted ⇒ ONE AUT-DRIFT question with the catalog's labels" \
  "$(jq -c '[length, .[0].tool_use_id, .[0].header, .[0].options]' <<<"$j" 2>&1)" '[1,"scope_hold","AUT-DRIFT",["Revise","Continue anyway","Defer"]]'
has "SQD1b … naming the requirement and the <old>..<new> pair" "$(jq -r '.[0].question' <<<"$j")" "(reqs/y.md, $SGV_y..$SGV_y2)"
check "SQD1c the AUT-DRIFT labels equal the catalog's" \
  "$(bash "$HERE/lane-policy.sh" catalog 2>/dev/null | awk -F'\t' '$1 == "AUT-DRIFT" { print $3 }')" "Revise|Continue anyway|Defer"
out="$(sq_ans '{"answers":{"0":"Extend Touches"}}' --owner-command "$OWN")"; rc=$?
check "SQD1d another question's label ⇒ refused exit 1, still held, nothing launched" \
  "$rc|$(sed -n 's/^- pause_reason: //p' "$sr_rf")|$(grep -c . "$SGR/launch.log" | tr -d ' ')" "1|scope_hold|0"
# SQD2 — Continue anyway ⇒ continue --gate AUT-DRIFT: it takes effect
out="$(sq_ans '{"answers":{"0":"Continue anyway"}}' --owner-command "$OWN" --via studio --answered-by owner)"; rc=$?
if [ "$rc" = 0 ] && grep -qx -- '- pause_reason: null' "$sr_rf" \
   && [ "$(grep -c " scope re-gate released (continue — superseded requirement $SGV_y..$SGV_y2)$" "$sr_rf")" = 1 ] \
   && grep -qF "LAUNCH $SGL/L2 --continue --owner-command $OWN" "$SGR/launch.log"; then
  ok "SQD2 Continue anyway ⇒ continue --gate AUT-DRIFT: released with the superseded pair, lane-launch --continue"
else bad "SQD2 Continue anyway" "rc=$rc out=[$out] $(tail -n 2 "$sr_rf" | tr '\n' '|')"; fi
has "SQD2b the parent run file records the owner's AUT-DRIFT answer" "$(cat "$SGRF")" "scope re-gate: L2 owner answered AUT-DRIFT: Continue anyway (via studio)"
check "SQD2c … and the reader then reads the pair accepted (not asked again)" "$(bash "$S" lane-req-drift "$SGL/L2" 2>&1)" "accepted $SGV_y..$SGV_y2"
# SQD3 — the driver's RUN drift park: the row comes from the hold line's TEXT (no fetch), and is answerable
sg_fx4; sr_hold "drift $SGV_y..$SGV_y2 (reqs/y.md)"; : > "$SGR/launch.log"
check "SQD3 a RUN drift park ⇒ the AUT-DRIFT question" "$(sq_inbox | jq -c '[.[0].header, .[0].options]')" '["AUT-DRIFT",["Revise","Continue anyway","Defer"]]'
check "SQD3b … read with no fetch (no req-drift ref in the lane)" "$(git -C "$SGL/L2" for-each-ref refs/loomwright | wc -l | tr -d ' ')" "0"
out="$(sq_ans '{"answers":{"0":"Continue anyway"}}' --owner-command "$OWN")"; rc=$?
check "SQD3c … Continue anyway releases it with the superseded pair" \
  "$rc|$(grep -c " scope re-gate released (continue — superseded requirement $SGV_y..$SGV_y2)$" "$sr_rf")|$(grep -c "LAUNCH $SGL/L2 --continue" "$SGR/launch.log")" "0|1|1"
# SQD4 — a drift beside an overlap is still ONE question; Continue anyway answers both gates
sg_fx1; : > "$SGR/launch.log"
j="$(sq_inbox)"
check "SQD4 drift beside an overlap ⇒ ONE AUT-DRIFT question" "$(jq -c '[length, .[0].header]' <<<"$j")" '[1,"AUT-DRIFT"]'
has "SQD4b … naming the shared file and the other lane" "$(jq -r '.[0].question' <<<"$j")" "shares src/shared.ts with L1"
has "SQD4b2 … and saying what Continue anyway's parallel run costs (a hand-written conflict stops the wave build)" "$(jq -r '.[0].question' <<<"$j")" \
  "Continue anyway means a conflict in src/shared.ts (hand-written) stops the wave build until the coordinator integrates it (or asks you AUT-CONFLICT when it cannot)."
out="$(sq_ans '{"answers":{"0":"Continue anyway"}}' --owner-command "$OWN")"; rc=$?
check "SQD4c … Continue anyway ⇒ continue --gate AUT-DRIFT --gate AUT-OVERLAP: released, relaunched" \
  "$rc|$(sed -n 's/^- pause_reason: //p' "$sr_rf")|$(grep -c "LAUNCH $SGL/L2 --continue" "$SGR/launch.log")" "0|null|1"
has "SQD4d … the parent line names both the superseded requirement and the shared files" "$(cat "$SGRF")" \
  "scope re-gate: L2 continue on a superseded requirement reqs/y.md ($SGV_y..$SGV_y2); file set: continue in parallel — shares src/shared.ts with L1"
# SQD5 — Revise ⇒ revise --gate AUT-DRIFT (the requirement copy refreshed first); Defer ⇒ defer --gate AUT-DRIFT
sg_fx4; : > "$META_LOG"
out="$(sq_ans '{"answers":{"0":"Revise"}}' --owner-command "$OWN")"; rc=$?
has "SQD5 Revise ⇒ revise --gate AUT-DRIFT on the refreshed requirement" "$rc|$(cat "$SGRF")" \
  "scope re-gate: L2 revise — re-runs its Launch Pad phase (AUT-DRIFT) on the current requirement"
sg_fx4
out="$(sq_ans '{"answers":{"0":"Defer"}}' --owner-command "$OWN")"; rc=$?
check "SQD5b Defer ⇒ defer --gate AUT-DRIFT: removed, Queue row left open" \
  "$rc|$([ -d "$SGL/L2" ] && echo kept || echo removed)|$(grep -c '^- \[ \] reqs/y.md' "$SGRF" | tr -d ' ')" "0|removed|1"
# SQD6 — an unreadable requirement: the AUT-DRIFT question says continue is refused, and it is
sg_fx4; sr_hold "unreadable — requirement reqs/y.md: origin/no-such-meta cannot be fetched"; sq_before="$(cksum < "$sr_rf")"
j="$(STUB_MODE_LINE='on no-such-meta' sq_inbox)"
has "SQD6 an unreadable-requirement hold ⇒ AUT-DRIFT, saying continue is refused until it reads" "$(jq -r '.[0].header + " " + .[0].question' <<<"$j")" \
  "AUT-DRIFT L2 is held before its Supervisor phase: its requirement could not be read"
out="$(printf '%s' '{"answers":{"0":"Continue anyway"}}' | STUB_MODE_LINE='on no-such-meta' sq_env bash "$S" lane-answer "$SGL/L2" scope_hold --owner-command "$OWN" 2>&1)"; rc=$?
check "SQD6b … Continue anyway is refused (exit 1), the lane stays held" "$rc|$(sed -n 's/^- pause_reason: //p' "$sr_rf")" "1|scope_hold"
sg_meta -
