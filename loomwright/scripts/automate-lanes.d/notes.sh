# automate-lanes.d/notes.sh — an owner's note for a lane: writing one, leaving one for a lane that is WORKING
# (`lane-note`), listing them (`lane-status --json`), and naming the ones a lane never read when it ends.
#
# The folders under <lane>/.supervisor/inbox/owner-notes/ and what each means: automate-helpers.d/owner-notes.sh, whose
# gate condition holds the lane's merge while a note is waiting, or handed over and not reported back on. The lane's
# driver moves them on (automate-next-step.sh, "owner notes"). "read" here means only that the lane was handed the note.

LN_NOTE_FILE=""; LN_NOTE_ID=""; LN_NOTE_PATH=""; LN_NOTE_WHY=""
LN_NOTE_MAX=8192
# _lanes_note_check <path> — prints why it is not a note (return 1): unreadable, over the cap, a NUL byte, not UTF-8
# (jq's lossless round trip: an invalid byte comes back as U+FFFD), blank
_lanes_note_check() {
  local f="$1" n
  [ -n "$f" ] && [ -f "$f" ] && [ -r "$f" ] || { printf 'is not a readable file: %s' "${f:-<none>}"; return 1; }
  n="$(wc -c < "$f" | tr -d ' ')"
  case "$n" in ''|*[!0-9]*) printf 'could not be sized'; return 1 ;; esac
  [ "$n" -le "$LN_NOTE_MAX" ] || { printf 'is %s bytes, over the %s-byte cap' "$n" "$LN_NOTE_MAX"; return 1; }
  [ "$(tr -d '\000' < "$f" | wc -c | tr -d ' ')" = "$n" ] || { printf 'holds a NUL byte'; return 1; }
  jq -Rsj . < "$f" 2>/dev/null | cmp -s - "$f" || { printf 'is not UTF-8 text'; return 1; }
  grep -q '[^[:space:]]' "$f" 2>/dev/null || { printf 'is blank'; return 1; }
  return 0
}
# _lanes_note_prepare <note file> <via> [caller id] — writes the file as one note for LN_RUN into the inbox's .new/
# folder, which no driver and no gate reads, and runs the metadata scrub over it (meta-sync.sh scrub, the lane's own
# allowlist): the driver copies the note verbatim into the run file, whose metadata push that scrub refuses whole (a
# home path, an e-mail, a token, a foreign repo slug). Sets LN_NOTE_ID / LN_NOTE_PATH. Returns 5 with LN_NOTE_WHY when
# the scrub refuses it or cannot run (fail CLOSED), 1 when it cannot be written; nothing is left behind on either.
_lanes_note_prepare() {
  local d=".supervisor/inbox/owner-notes/.new" id lst out src
  LN_NOTE_ID=""; LN_NOTE_PATH=""; LN_NOTE_WHY=""
  id="note-$(date -u +%Y%m%dT%H%M%SZ)-$(od -An -N4 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')"
  case "$id" in note-*Z-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) return 1 ;; esac
  mkdir -p "$LN_DIR/$d" 2>/dev/null || return 1
  LN_NOTE_PATH="$LN_DIR/$d/$id.json"
  jq -n --rawfile n "$1" --arg id "$id" --arg r "$LN_RUN" --arg at "$(now_utc)" --arg v "$2" --arg c "${3:-}" \
    '{schema_version: 1, id: $id, run_id: $r, note: $n, at: $at, via: $v} + (if $c == "" then {} else {caller_id: $c} end)' \
    > "$LN_NOTE_PATH" 2>/dev/null || { _lanes_note_discard; return 1; }
  lst="$LN_ROOT/$LN_LANE.note-scrub.$$"
  printf '%s/%s.json\n' "$d" "$id" > "$lst" 2>/dev/null || { _lanes_note_discard; return 1; }
  out="$(bash "$META_SYNC" scrub --root "$LN_DIR" --paths-from "$lst" 2>&1 </dev/null)"; src=$?
  rm -f "$lst" 2>/dev/null
  case "$src" in
    0) LN_NOTE_ID="$id"; return 0 ;;
    2) LN_NOTE_WHY="the metadata scrub refuses its text ($(printf '%s\n' "$out" | sed -n 's/^meta_sync: scrub-hit [^:]*:[^:]*: //p' | head -n 1)); the lane's run file could not be pushed with it" ;;
    *) LN_NOTE_WHY="the metadata scrub could not check it (meta-sync.sh scrub exited $src)" ;;
  esac
  _lanes_note_discard; return 5
}
_lanes_note_discard() { [ -z "$LN_NOTE_PATH" ] || rm -f "$LN_NOTE_PATH" 2>/dev/null; LN_NOTE_PATH=""; LN_NOTE_ID=""; }

# _lanes_notes_mark — <lanes root>/<lane>.takes-notes, beside the lane (a launch writes nothing inside it): this lane's
# session runs a driver that looks for notes at every step. Written by lane-launch where it sends the session a new
# command (launch, --resume-run), from this same plugin root; a session that only continues keeps what it had; removed
# with the lane. A failed write only makes lane-note refuse the lane.
_lanes_notes_mark() { : > "$LN_DIR.takes-notes" 2>/dev/null || true; }

# _lanes_notes_of <lane checkout> — every note of the lane as one JSON array, oldest first; `null` when they cannot be
# read (never an empty list for "could not tell"). A rejected file is not a note and is not listed.
_lanes_notes_of() {
  local s="$1/.supervisor" d f fs=()
  for d in "" /inbox /inbox/owner-notes; do
    [ -e "$s$d" ] || { echo '[]'; return 0; }
    [ -d "$s$d" ] && [ -r "$s$d" ] && [ -x "$s$d" ] || { echo null; return 0; }
  done
  s="$s/inbox/owner-notes"
  for d in "" /handed /consumed /closed; do
    [ -e "$s$d" ] || continue
    [ -d "$s$d" ] && [ -r "$s$d" ] && [ -x "$s$d" ] || { echo null; return 0; }
    for f in "$s$d"/*.json; do [ -e "$f" ] && fs+=("$f"); done
  done
  [ "${#fs[@]}" -gt 0 ] || { echo '[]'; return 0; }
  jq -n -c '[inputs | (input_filename | split("/") | .[-2]) as $in
    | {id, caller_id: (.caller_id // null), queued_at: .at,
       state: (if $in == "closed" then "closed_unread" elif $in == "consumed" or .read_at then "read" else "waiting" end),
       read_at: (.read_at // null), closed_at: (.closed_at // null), holds_merge: ($in == "owner-notes" or $in == "handed")}]
    | sort_by(.queued_at, .id)' "${fs[@]}" 2>/dev/null || echo null
}
# _lanes_notes_doc <status JSON> — the document with `notes` added to every lanes[] object (lane-status-json.md): the
# lane's own files, or, once it is removed, the record _lanes_notes_end left. The input unchanged when it cannot add it.
_lanes_notes_doc() {
  local doc="$1" m="{}" lane path n x out
  while IFS="$(printf '\t')" read -r lane path; do
    [ -n "$lane" ] || continue
    if [ -d "$path" ]; then n="$(_lanes_notes_of "$path")"
    elif [ -e "$path.notes.json" ]; then n="$(jq -c '.notes | arrays' "$path.notes.json" 2>/dev/null)"
    else n='[]'; fi
    x="$(jq -c --arg l "$lane" --argjson n "${n:-null}" '. + {($l): $n}' <<<"$m" 2>/dev/null)" && [ -n "$x" ] && m="$x"
  done <<<"$(jq -r '.lanes[]? | [.lane, .path] | @tsv' <<<"$doc" 2>/dev/null)"
  out="$(jq -c --argjson m "$m" '.lanes |= map(. + {notes: $m[.lane]})' <<<"$doc" 2>/dev/null)" && [ -n "$out" ] && { printf '%s' "$out"; return 0; }
  printf '%s' "$doc"
}

# _lanes_notes_say <command> <lane> <notes JSON> — one line per closed-unread note, on the output and on the parent
# run's ## Progress; unreadable notes are said to be unreadable
_lanes_notes_say() {
  local id prf="$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md"
  [ "$3" != null ] || { echo "$1: $2 — its owner notes could not be read, so whether one was left unread is unknown"; return 0; }
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    echo "$1: $2 — owner note $id closed unread — the lane ended before it was handed the note"
    [ ! -f "$prf" ] || bash "$HELPERS" progress-append "$prf" "$(now_utc) owner note $id closed unread — $2 ended before it was handed the note" >/dev/null 2>&1 </dev/null || true
  done <<<"$(jq -r '.[] | select(.state == "closed_unread") | .id' <<<"$3" 2>/dev/null)"
}
# _lanes_notes_end <command> — right before a lane's checkout is deleted (its launch lock held): the lane's notes are
# kept as <lanes root>/<lane>.notes.json, a waiting one as closed_unread, and each of those is named.
_lanes_notes_end() {
  local now before after
  rm -f "$LN_DIR.takes-notes" 2>/dev/null
  now="$(now_utc)"; before="$(_lanes_notes_of "$LN_DIR")"
  [ "$before" != '[]' ] || return 0
  after="$(jq -c --arg t "$now" 'if . == null then null else map((if .state == "waiting" then . + {state: "closed_unread", closed_at: $t} else . end) | .holds_merge = false) end' <<<"$before" 2>/dev/null)"
  jq -n --argjson n "${after:-null}" --arg t "$now" --arg l "$LN_LANE" '{schema_version: 1, lane: $l, at: $t, notes: $n}' > "$LN_DIR.notes.json" 2>/dev/null \
    || echo "$1: $LN_LANE — its owner notes could not be recorded beside the lane (the salvage holds them)"
  # the ones closed before now were named then (_lanes_notes_shut)
  _lanes_notes_say "$1" "$LN_LANE" "$(jq -c --arg t "$now" 'if . == null then null else map(select(.closed_at == $t)) end' <<<"${after:-null}" 2>/dev/null)"
}
# _lanes_notes_shut <command> — a lane closed out after its merge, its checkout kept (its launch lock held): each note it
# was never handed moves to closed/ and is named.
_lanes_notes_shut() {
  local d="$LN_DIR/.supervisor/inbox/owner-notes" f id ids=""
  for f in "$d"/*.json "$d"/handed/*.json; do
    [ -f "$f" ] && ! jq -e '.read_at' "$f" >/dev/null 2>&1 || continue
    id="$(basename "$f" .json)"
    { mkdir -p "$d/closed" && jq --arg t "$(now_utc)" '. + {closed_at: $t} | del(.due)' "$f" > "$d/closed/$id.json.tmp" \
        && mv -f "$d/closed/$id.json.tmp" "$d/closed/$id.json" && rm -f "$f"; } 2>/dev/null \
      || { rm -f "$d/closed/$id.json.tmp" 2>/dev/null; echo "$1: $LN_LANE — owner note $id was never read and could not be closed"; continue; }
    ids="$ids $id"
  done
  [ -z "$ids" ] || _lanes_notes_say "$1" "$LN_LANE" "$(printf '%s\n' $ids | jq -R '{id: ., state: "closed_unread"}' | jq -s -c .)"
}

# _lanes_note_known <caller id> <note file|''> — the first outcome of a note this caller already sent: prints its line
# and returns 0 (5 when the id was used for other words); returns 1 when the id is new.
_lanes_note_known() {
  local d="$LN_DIR/.supervisor/inbox/owner-notes" f n moved k
  # the driver may move a file on while this reads: a listed file that is gone means one more look
  for k in 1 2 3; do
    moved=""
    for f in "$d"/*.json "$d"/handed/*.json "$d"/consumed/*.json "$d"/closed/*.json; do
      case "$f" in *'/*.json') continue ;; esac
      n="$(cat "$f" 2>/dev/null)" && [ -n "$n" ] || { moved=1; continue; }
      [ "$(jq -r '.caller_id // empty' <<<"$n" 2>/dev/null)" = "$1" ] || continue
      if ! jq -j '.note' <<<"$n" 2>/dev/null | cmp -s - "$2"; then _lanes_note_no "$LN_LANE" id_reused "id $1 was already sent with other words"; return 5; fi
      _lanes_note_yes "$LN_LANE" "$(jq -r .id <<<"$n" 2>/dev/null)" "already queued under id $1"; return 0
    done
    [ -n "$moved" ] || break
  done
  return 1
}
_lanes_note_yes() { echo "lane-note: NOTE_QUEUED — $1 — $2 — $3"; }
_lanes_note_no() { echo "lane-note: NOTE_UNDELIVERED — $1 — $2 — $3 — nothing queued; the note file is untouched"; }
# lane-note <lane_dir> --note-file <path> [--id <caller id>] — leaves the owner's note for a lane whose session is live.
# It starts, stops and signals nothing: the driver takes the note when the lane's current step ends. The write itself is
# automate-helpers.sh owner-note-queue, under the merge lock, so either the note is in place before the lane's merge or
# this answers that the PR has merged. Exit 0 queued · 6 already merged · 5 not queued (the reason on the line).
lanes_note() {
  local dir="" f="" cid="" why pid st q out rc
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --note-file) _lanes_need "$#" lane-note "$1"; f="$2"; shift 2 ;;
      --id) _lanes_need "$#" lane-note "$1"; cid="$2"; shift 2
        [[ "$cid" =~ ^[A-Za-z0-9._:-]{1,80}$ ]] || { _lanes_note_no "$(basename "${dir:-<none>}")" id_invalid "--id takes 1 to 80 of A-Z a-z 0-9 . _ : -"; return 5; } ;;
      *) [ -z "$dir" ] || die "lane-note: unexpected argument '$1'"; dir="$1"; shift ;;
    esac
  done
  if ! _lane_ctx "$dir"; then
    # a lane already removed: its record still answers a caller who asks again with the same id
    out="$([ -z "$cid" ] || jq -r --arg c "$cid" '[.notes[]? | select(.caller_id == $c)][0] // empty | .id + "\t" + .state' "${dir%/}.notes.json" 2>/dev/null)"
    if [ -n "$out" ]; then
      _lanes_note_yes "$(basename "$dir")" "${out%%$'\t'*}" "already queued under id $cid; the lane has ended ($(printf '%s' "${out#*$'\t'}" | tr '_' ' '))"; return 0
    fi
    _lanes_note_no "${dir:-<none>}" no_such_lane "not a lane (no valid .supervisor/lane.json)"; return 5
  fi
  why="$(_lanes_note_check "$f")" || { _lanes_note_no "$LN_LANE" note_invalid "the note file $why"; return 5; }
  _lanes_launch_lock || { _lanes_note_no "$LN_LANE" lane_busy "$LN_LOCK_WHY; try again"; return 5; }
  _lanes_note_locked "$f" "$cid"; rc=$?
  _lanes_note_discard; _lanes_launch_unlock
  return "$rc"
}
# _lanes_note_locked <note file> <caller id|''> — lane-note's part under the lane's launch lock (no launch, answer or
# removal of this lane runs meanwhile)
_lanes_note_locked() {
  local pid st q out rc
  if [ -n "$2" ]; then _lanes_note_known "$2" "$1"; rc=$?; [ "$rc" = 1 ] || return "$rc"; fi
  if [ "$(_lanes_rf_status "$LN_DIR/.supervisor/automate/$LN_RUN.md")" = done ]; then
    _lanes_note_no "$LN_LANE" run_done "run $LN_RUN reads ## Status: done; there is nothing left to act on"; return 5
  fi
  if q="$(_lanes_pending_question "$LN_INBOX")"; then
    _lanes_note_no "$LN_LANE" question_pending "the lane waits for the answer to $q; put the note in that answer (lane-answer --note-file)"; return 5
  fi
  pid="$(_lt_get "$LN_TABLE" "$LN_LANE" 5)"; st="$(_lt_get "$LN_TABLE" "$LN_LANE" 6)"
  if ! lanes_proc_alive "$pid" "$st" "$LN_DIR"; then
    _lanes_note_no "$LN_LANE" not_running "no live session; send it with lane-launch $LN_DIR --resume-run $LN_RUN --owner-note-file <path>"; return 5
  fi
  if [ ! -e "$LN_DIR.takes-notes" ]; then
    _lanes_note_no "$LN_LANE" driver_too_old "this lane was started by a version that does not look for notes while it works; it takes one after its next lane-launch --resume-run"; return 5
  fi
  _lanes_note_prepare "$1" lane-note "$2"; rc=$?
  case "$rc" in 0) ;; 5) _lanes_note_no "$LN_LANE" note_invalid "$LN_NOTE_WHY"; return 5 ;; *) _lanes_note_no "$LN_LANE" inbox_unwritable "cannot write into the lane's note inbox"; return 5 ;; esac
  # a merge in progress on the same branch is waited for, but only briefly: the caller can simply send again
  out="$(LOOMWRIGHT_MERGE_LOCK_WAIT="${LOOMWRIGHT_MERGE_LOCK_WAIT:-20}" bash "$HELPERS" owner-note-queue "$LN_DIR" "$LN_NOTE_PATH" 2>/dev/null </dev/null)"; rc=$?
  out="$(printf '%s\n' "$out" | tail -n 1)"
  case "$rc:$out" in
    "0:queued "*) _lanes_note_yes "$LN_LANE" "$LN_NOTE_ID" "the lane is handed it with its next step, or at its next --resume if it parks first; until it has reported back its PR does not merge through the gate (a merge by hand is not held)"; return 0 ;;
    "3:merged "*) echo "lane-note: ALREADY_MERGED — $LN_LANE — ${out#merged } — nothing queued; the note file is untouched"; return 6 ;;
    "4:busy "*) _lanes_note_no "$LN_LANE" merge_in_progress "${out#busy }; try again" ;;
    "5:unreadable "*) _lanes_note_no "$LN_LANE" merge_state_unreadable "${out#unreadable } could not be read, so whether the PR has merged is unknown; try again" ;;
    *) _lanes_note_no "$LN_LANE" queue_failed "owner-note-queue exited $rc" ;;
  esac
  return 5
}
