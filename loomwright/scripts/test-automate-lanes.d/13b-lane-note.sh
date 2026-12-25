declare -F tal_pgrep >/dev/null && [ -n "${T:-}" ] && [ -d "$T" ] || { echo "${BASH_SOURCE[0]##*/}: run via test-automate-lanes.sh, never standalone (its kills need the suite's \$T)" >&2; exit 2; }
# test-automate-lanes.d/13b-lane-note.sh — sourced by test-automate-lanes.sh (after 13-owner-note: it reuses its on_*
# helpers and, through it, 08-scope-regate's NF fixture and real driver).
#
# LN — `lane-note`: the owner's note for a lane that is WORKING (run automate-2026-12-17-202218, L31, 2026-12-24: the
# only command refused with lane_running, and the PR merged by itself before any park). The gate's side is
# test-automate-helpers.d/06d-owner-note-gate.sh, the driver's test-automate-next-step.d/26-lane-owner-note.sh.
echo "-- LN. lane-note: a note for a working lane"
LN_RECF="$SGL/L2.notes.json"; LN_LJ="$SGL/L2/.supervisor/lane.json"
printf '#!/usr/bin/env bash\ncase "$*" in "pr view "*"--json state"*) cat "%s/ln-state" 2>/dev/null || exit 1 ;; *) exit 1 ;; esac\n' "$SGR" > "$SGR/ln-gh"; chmod +x "$SGR/ln-gh"
ln_note() { LOOMWRIGHT_LANES_HELPERS="$HERE/automate-helpers.sh" LOOMWRIGHT_GH_BIN="$SGR/ln-gh" LOOMWRIGHT_MERGE_LOCK_WAIT=1 bash "$S" lane-note "$SGL/L2" "$@" 2>&1; }
ln_reset() { # L2 parked, no live session, no notes
  nf_base; nf_fail phase_died >/dev/null; rm -rf "$SGL/L2/.supervisor/inbox"; rm -f "$LN_RECF"
  awk -F'\t' -v OFS='\t' '$1 == "L2" { $8 = "launched"; $10 = "-" } { print }' "$SGT" > "$SGT.t" && mv "$SGT.t" "$SGT"
  git -C "$SGL/L2" config remote.origin.url https://github.com/o/r.git
  git -C "$SGL/L2" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}
ln_live() { # … and launched again: a live session, the takes-notes mark beside it
  ln_reset; STUB_MODE=sleep on_launch "$SGL/L2" --owner-command "$OWN" --resume-run "$NF_RUN" >/dev/null
  LN_PID="$(awk -F'\t' '$1 == "L2" { print $5 }' "$SGT")"
}
ln_stop() { [ -n "${LN_PID:-}" ] && [ "$LN_PID" != - ] && kill -TERM "$LN_PID" 2>/dev/null; wait_gone "$SGL/L2"; }
ln_pr() { sed -i.bak "s#| pr: [^|]* |#| pr: $1 |#" "$NF_RF"; rm -f "$NF_RF.bak"; }
ln_json() { LOOMWRIGHT_GH_BIN="$SGR/bin/gh" bash "$S" lane-status "$SGRF" --json 2>/dev/null | jq -c '.lanes[] | select(.lane == "L2") | .notes'; }

# LN1 — a working lane: queued, byte for byte, its session untouched, listed as waiting and holding the merge
ln_live; n_ln="$(claude_calls)"
out="$(ln_note --note-file "$ON_NOTE" --id studio-1)"; rc=$?
ln_f="$(find "$ON_INBOX" -maxdepth 1 -name '*.json' 2>/dev/null | head -n 1)"; ln_id="$(jq -r .id "$ln_f" 2>/dev/null)"
check "LN1 a working lane ⇒ NOTE_QUEUED, exit 0, one note; its session is the same live process, nothing spawned" \
  "$rc|$(on_notes)|$(printf '%s\n' "$out" | grep -c "^lane-note: NOTE_QUEUED — L2 — $ln_id — ")|$(kill -0 "$LN_PID" 2>/dev/null && echo live)|$(( $(claude_calls) - n_ln ))" "0|1|1|live|0"
check "LN1b … the note byte for byte, for the lane's own run, with the caller's id" \
  "$([ "$(jq -j .note "$ln_f" 2>/dev/null; printf x)" = "${ON_TEXT}x" ] && echo same)|$(jq -r '[.run_id, .caller_id, .via] | join("|")' "$ln_f" 2>/dev/null)" "same|$NF_RUN|studio-1|lane-note"
check "LN1c lane-status --json lists it: waiting, holding the merge" \
  "$(ln_json | jq -r --arg id "$ln_id" '.[0] | [(.id == $id), .caller_id, .state, .read_at, .holds_merge, (.queued_at | test("^20"))] | map(tostring) | join("|")')" "true|studio-1|waiting|null|true|true"

# LN2 — the same id again: one note, the first outcome; the same id with other words is refused
out="$(ln_note --note-file "$ON_NOTE" --id studio-1)"; rc=$?
printf 'other words\n' > "$SGR/ln-other.txt"; out2="$(ln_note --note-file "$SGR/ln-other.txt" --id studio-1)"; rc2=$?
check "LN2 the same id twice ⇒ queued once, the second call answers with the first note" "$rc|$(on_notes)|$(printf '%s\n' "$out" | grep -c "^lane-note: NOTE_QUEUED — L2 — $ln_id — ")" "0|1|1"
check "LN2b … with another text ⇒ NOTE_UNDELIVERED id_reused, exit 5" "$rc2|$(on_notes)|$(printf '%s\n' "$out2" | grep -c '^lane-note: NOTE_UNDELIVERED — L2 — id_reused — ')" "5|1|1"

# LN3 — the PR: open ⇒ queued; merged ⇒ ALREADY_MERGED and nothing queued; unreadable ⇒ nothing queued
rm -rf "$ON_INBOX"; ln_pr https://github.com/o/r/pull/9; ln3=""
for s in OPEN MERGED -; do
  if [ "$s" = - ]; then rm -f "$SGR/ln-state"; else printf '{"state":"%s"}\n' "$s" > "$SGR/ln-state"; fi
  out="$(ln_note --note-file "$ON_NOTE")"; rc=$?
  ln3="$ln3$rc,$(on_notes),$(printf '%s\n' "$out" | sed -nE '1s/^lane-note: ([A-Z_]+) — L2 — ([^ ]+).*/\1,\2/p' | sed 's/,note-.*/,note-/') "; rm -rf "$ON_INBOX"
done
check "LN3 PR open ⇒ queued; merged ⇒ ALREADY_MERGED exit 6, nothing queued; unreadable ⇒ exit 5, nothing queued" "$ln3" \
  "0,1,NOTE_QUEUED,note- 6,0,ALREADY_MERGED,https://github.com/o/r/pull/9 5,0,NOTE_UNDELIVERED,merge_state_unreadable "
ln_pr null

# LN4 — not a note, a bad id, a text the metadata scrub refuses ⇒ refused, never visible to the driver
ln4=""
for a in "--note-file $SGR/on-missing.txt" "--note-file $SGR/on-blank.txt" "--note-file $SGR/on-big.txt" "--note-file $SGR/on-latin1.txt" "--note-file $ON_NOTE --id a/b"; do
  out="$(ln_note $a)"; ln4="$ln4$?$(printf '%s\n' "$out" | sed -nE '1s/^lane-note: NOTE_UNDELIVERED — L2 — ([a-z_]+) — .*/\1/p') "
done
out="$(LOOMWRIGHT_LANES_META_SYNC="$SGR/on-scrub.sh" ln_note --note-file "$ON_NOTE")"; ln4="$ln4$?$(printf '%s\n' "$out" | grep -c 'note_invalid — the metadata scrub refuses its text (home_path)')"
check "LN4 a missing, blank, too big or non-UTF-8 file, a bad id, a scrub hit ⇒ exit 5, nothing queued" "$ln4|$(on_notes)|$(find "$ON_INBOX" -name '*.json' 2>/dev/null | grep -c . | tr -d ' ')" \
  "5note_invalid 5note_invalid 5note_invalid 5note_invalid 5id_invalid 51|0|0"

# LN5 — a lane whose driver would not look (launched by an older version: no mark) ⇒ refused
rm -f "$SGL/L2.takes-notes"
out="$(ln_note --note-file "$ON_NOTE")"; rc=$?
check "LN5 a lane launched before lane-note existed ⇒ NOTE_UNDELIVERED driver_too_old, nothing queued" "$rc|$(on_notes)|$(printf '%s\n' "$out" | grep -c '^lane-note: NOTE_UNDELIVERED — L2 — driver_too_old — ')" "5|0|1"
ln_stop

# LN6 — no live session: refused, naming the command that works; a pending question, a done run, no lane
out="$(ln_note --note-file "$ON_NOTE")"; rc=$?
check "LN6 a stopped lane ⇒ not_running, naming lane-launch --resume-run --owner-note-file, nothing queued" \
  "$rc|$(on_notes)|$(printf '%s\n' "$out" | grep -c "^lane-note: NOTE_UNDELIVERED — L2 — not_running — .*--resume-run $NF_RUN --owner-note-file")" "5|0|1"
mkdir -p "$SGL/L2/.supervisor/inbox/questions"; printf '{"tool_use_id":"toolu_ln","asked_at":"2026-12-25T12:00:00Z","questions":[{"question":"q","options":[{"label":"a"}]}]}\n' > "$SGL/L2/.supervisor/inbox/questions/toolu_ln.json"
out="$(ln_note --note-file "$ON_NOTE")"; rc=$?; rm -f "$SGL/L2/.supervisor/inbox/questions/toolu_ln.json"
check "LN6b a lane waiting on its own question ⇒ question_pending: the answer carries the note" "$rc|$(on_notes)|$(printf '%s\n' "$out" | grep -c '^lane-note: NOTE_UNDELIVERED — L2 — question_pending — ')" "5|0|1"
sed -i.bak 's/^## Status: .*/## Status: done/' "$NF_RF"; rm -f "$NF_RF.bak"
out="$(ln_note --note-file "$ON_NOTE")"; rc=$?
out2="$(bash "$S" lane-note "$SGR/not-a-lane" --note-file "$ON_NOTE" 2>&1)"; rc2=$?
check "LN6c a done run ⇒ run_done; no such lane ⇒ no_such_lane" "$rc|$rc2|$(printf '%s\n%s\n' "$out" "$out2" | grep -cE '^lane-note: NOTE_UNDELIVERED — (L2 — run_done|.*not-a-lane — no_such_lane) — ')" "5|5|2"

# LN7 — the lane dies with the note waiting: it keeps it, starts nothing, and reads it on its next resume
ln_live; ln_note --note-file "$ON_NOTE" --id studio-7 >/dev/null; n_ln="$(claude_calls)"; ln_stop
ln7="$(on_notes)|$(( $(claude_calls) - n_ln ))"; ln_id="$(jq -r .id "$ON_INBOX"/*.json 2>/dev/null)"
out="$(nf_resume on-1)"
check "LN7 a dead lane keeps its note and is not started by it; its next resume hands it over" \
  "$ln7|$(jq -r '[.owner_notes[].id] | join(",")' <<<"$out" 2>/dev/null)|$(ln_json | jq -r '.[0] | [.state, (.read_at != null), .holds_merge] | map(tostring) | join("|")')" "1|0|$ln_id|read|true|true"
# LN7b — that session ends without reporting back; another session's resume is handed the note, recorded once
out="$(nf_resume on-1 | jq -c 'has("owner_notes")' 2>/dev/null)"
sed -i.bak "s/on-1/on-2/g" "$SGL/L2/.supervisor/automate/$NF_RUN.next-step.json" 2>/dev/null; rm -f "$SGL/L2/.supervisor/automate/$NF_RUN.next-step.json.bak"
jq '.read_sid = "gone"' "$ON_INBOX/handed/$ln_id.json" > "$ON_INBOX/t" && mv "$ON_INBOX/t" "$ON_INBOX/handed/$ln_id.json"
out2="$(nf_resume on-1)"
check "LN7b the same session's resume does not repeat it; another session's does, recorded once" "$out|$(jq -r '[.owner_notes[].id] | join(",")' <<<"$out2" 2>/dev/null)|$(grep -c " owner note $ln_id (" "$NF_RF" | tr -d ' ')" "false|$ln_id|1"

# LN8 — unreadable notes read null, never "none"
rm -rf "$ON_INBOX"; : > "$ON_INBOX"; ln8="$(ln_json)"; rm -f "$ON_INBOX"
check "LN8 lane-status --json: notes null when they cannot be read, [] when there are none" "$ln8|$(ln_json)" "null|[]"
check "LN8b lane-launch marks the lane as one that takes notes, beside it and never inside" "$([ -e "$SGL/L2.takes-notes" ] && echo marked)|$(grep -c owner_notes "$LN_LJ")" "marked|0"

# LN9 — the lane is removed with a note it never read: reported closed unread, on the command and in lane-status
ln_live; ln_note --note-file "$ON_NOTE" --id studio-9 >/dev/null; ln_stop; ln_id="$(jq -r .id "$ON_INBOX"/*.json 2>/dev/null)"
out="$( . "$S" >/dev/null 2>&1; _lane_ctx "$SGL/L2" && _lanes_notes_end lane-remove )"
mv "$SGL/L2" "$SGR/L2.kept"; sed -i.bak "$(printf 's/^\\(L2\t.*\t\\)launched\t/\\1removed\t/')" "$SGT"; rm -f "$SGT.bak"
check "LN9 a removed lane's unread note ⇒ named closed unread, and lane-status --json still lists it" \
  "$(printf '%s\n' "$out" | grep -c "^lane-remove: L2 — owner note $ln_id closed unread")|$(ln_json | jq -r '.[0] | [.id, .caller_id, .state, .read_at, (.closed_at != null), .holds_merge] | map(tostring) | join("|")')" "1|$ln_id|studio-9|closed_unread|null|true|false"
out="$(ln_note --note-file "$ON_NOTE" --id studio-9)"; rc=$?
check "LN9b … the same id sent after the removal still answers with that note" "$rc|$(printf '%s\n' "$out" | grep -c "^lane-note: NOTE_QUEUED — L2 — $ln_id — .*closed unread")" "0|1"
mv "$SGR/L2.kept" "$SGL/L2"; rm -f "$LN_RECF"
check "LN9c every removal goes through it: lane-remove and the scope re-gate's defer / drop" \
  "$(grep -c '_lanes_notes_end ' "$HERE/automate-lanes.d/remove.sh" "$HERE/automate-lanes.d/scope.sh" | sed 's/.*://' | tr '\n' ',')" "1,1,"

# LN9d — a note an earlier version delivered (consumed/, no read_at) is a read one, never "closed unread"
rm -rf "$ON_INBOX"; mkdir -p "$ON_INBOX/consumed"
printf '{"schema_version":1,"id":"note-20261225T100000Z-00000003","run_id":"r","note":"c","at":"2026-12-25T10:00:00Z","caller_id":"old"}\n' > "$ON_INBOX/consumed/note-20261225T100000Z-00000003.json"
out="$( . "$S" >/dev/null 2>&1; _lane_ctx "$SGL/L2"; _lanes_notes_of "$SGL/L2" | jq -r '.[0].state'; _lanes_notes_end lane-remove )"; rm -f "$LN_RECF"
check "LN9d a note delivered by an earlier version reads read, and a removal does not name it" "$out" "read"
# LN9e — the driver moves the note on while the same id is looked up: still the first note, never a second one
mv "$ON_INBOX/consumed/note-20261225T100000Z-00000003.json" "$ON_INBOX/"
out="$( . "$S" >/dev/null 2>&1; _lane_ctx "$SGL/L2"; printf c > "$SGR/ln-c"
  cat() { [ ! -f "$ON_INBOX/note-20261225T100000Z-00000003.json" ] || command mv "$ON_INBOX/note-20261225T100000Z-00000003.json" "$ON_INBOX/consumed/"; command cat "$@"; }
  _lanes_note_known old "$SGR/ln-c" )"
check "LN9e a note moved on during the lookup is still found" "$(printf '%s\n' "$out" | grep -c '^lane-note: NOTE_QUEUED — L2 — note-20261225T100000Z-00000003 — ')" 1

# LN10 — closed out after a merge by hand: the unread note moves to closed/, a read one stays read
rm -rf "$ON_INBOX"; mkdir -p "$ON_INBOX/handed"
printf '{"schema_version":1,"id":"note-20261225T120000Z-00000001","run_id":"r","note":"a","at":"2026-12-25T12:00:00Z"}\n' > "$ON_INBOX/note-20261225T120000Z-00000001.json"
printf '{"schema_version":1,"id":"note-20261225T110000Z-00000002","run_id":"r","note":"b","at":"2026-12-25T11:00:00Z","read_at":"2026-12-25T11:05:00Z"}\n' > "$ON_INBOX/handed/note-20261225T110000Z-00000002.json"
out="$( . "$S" >/dev/null 2>&1; _lane_ctx "$SGL/L2" && _lanes_notes_shut lane-convert-ready )"
check "LN10 a close-out after the merge names the unread note closed unread; the read one stays read" \
  "$(printf '%s\n' "$out" | grep -c '^lane-convert-ready: L2 — owner note note-20261225T120000Z-00000001 closed unread')|$(printf '%s\n' "$out" | grep -c .)|$(find "$ON_INBOX/closed" -name '*.json' | grep -c . | tr -d ' ')|$(sed -i.bak "$(printf 's/^\\(L2\t.*\t\\)removed\t/\\1launched\t/')" "$SGT"; rm -f "$SGT.bak"; ln_json | jq -r 'map(.state) | join(",")')" "1|1|1|read,closed_unread"
rm -rf "$ON_INBOX"
