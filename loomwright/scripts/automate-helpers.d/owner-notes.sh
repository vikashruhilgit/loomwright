# --help usage (the `#:  ` lines): this family's segment of automate-helpers.sh --help, assembled
# by the dispatcher's _ah_usage in _AH_HELP_SEGMENTS order; fixture: fixtures/automate-helpers-help/owner-notes.golden.
#:  owner-note-queue <lane checkout> <prepared note file>  # automate-lanes.sh lane-note's write, under the merge lock: moves ONE checked note into the lane's note inbox, or says the lane's PR has merged (exit 3) and queues nothing; busy lock = exit 4, a state it cannot read = exit 5

# --------------------------------------------------------------------------- #
# owner-notes — a note left for a working lane is read before the lane's PR can merge.
# --------------------------------------------------------------------------- #
#
# Why: a lane whose run merges by itself (`merge: auto`) goes from its finished review to the merge inside one driver
# call, so the owner had no moment to be heard (run automate-2026-12-17-202218, L31, PR 1313: the owner's words went
# out as a public PR comment). Condition 10 of the merge gate holds the merge while a note is open.
#
# THE RECORD — files in <lane>/.supervisor/inbox/owner-notes/, one JSON object per note, moved between folders:
#  - *.json            waiting: queued, the lane has not been handed it
#  - handed/*.json     handed to the lane (its `read_at`), the lane has not reported back since
#  - consumed/*.json   handed over, and the lane reported back afterwards
#  - closed/*.json     closed unread: the lane was closed out before it was handed the note
#  - rejected/*.json   not a note the driver could take
#  - merged-pr         the PR the gate merged from this checkout (one URL), written inside the merge lock
# The first two folders are OPEN: they hold the merge. They must be files, not driver memory, because the gate runs as
# its own process inside the driver's call. `automate-lanes.sh lane-note` (and lane-launch --owner-note-file) writes the
# first; automate-next-step.sh moves a note on; automate-lanes.d/notes.sh closes one and lists them.
# "Handed over" is all any of this says: never that the lane did what the note asked.

_on_dir() { printf '%s/.supervisor/inbox/owner-notes' "$1"; }
_on_is_lane() { [ -e "$1/.supervisor/lane.json" ] || [ -L "$1/.supervisor/lane.json" ]; }

# _on_open <lane checkout> — _ON_N = its open notes, or _ON_WHY = why they cannot be read (fail CLOSED at the caller).
# An absent folder is no notes; one that is there but is not a readable folder is unreadable, never zero.
_on_open() {
  local s="$1/.supervisor" d f
  _ON_N=0; _ON_WHY=""
  for d in "" /inbox /inbox/owner-notes /inbox/owner-notes/handed; do
    [ -e "$s$d" ] || [ -L "$s$d" ] || return 0
    if [ ! -d "$s$d" ] || [ ! -r "$s$d" ] || [ ! -x "$s$d" ]; then
      _ON_WHY=".supervisor$d is not a folder that can be read"; return 0
    fi
    case "$d" in */owner-notes|*/handed) ;; *) continue ;; esac
    for f in "$s$d"/*.json; do
      if [ -e "$f" ] || [ -L "$f" ]; then _ON_N=$((_ON_N + 1)); fi
    done
  done
  return 0
}

# _on_pr_of <run file> — the PR its `## Current` names, or nothing
_on_pr_of() {
  awk '/^## / { c = ($0 == "## Current"); next }
    c && /^- item:/ { n = split($0, a, / \| /); for (i = 1; i <= n; i++) if (a[i] ~ /^pr: /) { v = substr(a[i], 5); gsub(/[ \t\r]/, "", v); if (v != "null" && v != "-") print v }; exit }' "$1" 2>/dev/null
}
_on_pr_key() { _ge_pr_parts "$1" | tr 'A-Z' 'a-z'; }   # owner<TAB>repo<TAB>number, for comparing two PR links

# _on_find <pr url> <checkout> — the lane that works on this PR, for a gate or verdict asked outside it: _ON_LANE = its
# checkout, read from the lane tables of <checkout>'s own runs (automate/*.lanes); empty when no lane there has the PR.
# _ON_WHY when a table, or a lane's run file that is there, cannot be read (which lane has the PR is then unknown).
_on_find() {
  local want t lane path run rf pr
  _ON_LANE=""; _ON_WHY=""
  want="$(_on_pr_key "$1")"
  [ -n "$want" ] || return 0
  for t in "$2"/.supervisor/automate/*.lanes; do
    [ -e "$t" ] || continue
    [ -f "$t" ] && [ -r "$t" ] || { _ON_WHY="the lane table ${t##*/} cannot be read"; return 0; }
    while IFS=$'\t' read -r lane path run; do
      [ -n "$lane" ] && [ -d "$path" ] || continue   # a removed lane has no notes left to read
      rf="$path/.supervisor/automate/$run.md"
      [ -e "$rf" ] || continue
      [ -f "$rf" ] && [ -r "$rf" ] || { _ON_WHY="$lane's run file cannot be read"; return 0; }
      pr="$(_on_pr_of "$rf")"
      if [ -n "$pr" ] && [ "$(_on_pr_key "$pr")" = "$want" ]; then _ON_LANE="$path"; return 0; fi
    done < <(awk -F'\t' '$1 ~ /^L[0-9]+$/ { r[$1] = $1 "\t" $2 "\t" $4 } END { for (l in r) print r[l] }' "$t" 2>/dev/null)
  done
  return 0
}

# Condition 10 — no open owner note for the lane this PR belongs to. gate-eval reads it with the other conditions and
# AGAIN inside the merge lock, right before the merge (_ge_locked_merge): owner-note-queue takes that same lock, so a
# note is either in place before the merge reads it, or it finds the PR merged. There is no override.
_gec_cond10_owner_notes() {
  local lane="$root"
  if ! _on_is_lane "$root"; then
    _on_find "$url" "$root"
    if [ -n "$_ON_WHY" ]; then _ge_park "owner_notes_unreadable ($_ON_WHY)" unreadable; return 0; fi
    if [ -z "$_ON_LANE" ]; then _ge_na "no lane of this checkout has the PR"; return 0; fi
    lane="$_ON_LANE"
  fi
  _on_open "$lane"
  if [ -n "$_ON_WHY" ]; then _ge_park "owner_notes_unreadable ($_ON_WHY)" unreadable; return 0; fi
  if [ "$_ON_N" -gt 0 ]; then
    _ge_park "owner_note_unread ($_ON_N owner note(s) this lane has not been handed and reported back on)"
  fi
  return 0
}

# _on_merged <pr url> <checkout> — inside the merge lock, right after the merge: the PR this lane's gate merged, on
# disk, so a queue call whose GitHub read still says OPEN is not misled. Best effort; not a lane ⇒ nothing.
_on_merged() {
  _on_is_lane "$2" || return 0
  { mkdir -p "$(_on_dir "$2")" && printf '%s\n' "$1" > "$(_on_dir "$2")/merged-pr"; } 2>/dev/null || true
}

# _on_repo_of <checkout> <pr url or ""> — owner<TAB>repo as the gate names the lock: from the PR, else origin
_on_repo_of() {
  if [ -n "$2" ]; then _ge_pr_parts "$2" | cut -f1-2; return 0; fi
  git -C "$1" remote get-url origin 2>/dev/null | sed -nE 's#^.*[:/]([^/:]+)/([^/]+)/?$#\1	\2#p' | sed 's/\.git$//'
}

# owner-note-queue <lane checkout> <prepared note file> — see the header. The lock is per base branch and is taken also
# while the lane has no PR: a queue call that waited must see a PR that was opened and merged meanwhile. The run file's
# PR is read again under the lock; if it names another repository than the lock does, that lock is taken instead.
# One line on stdout: `queued <file>` (0) · `merged <pr>` (3) · `busy <why>` (4) · `unreadable <why>` (5). On 3, 4
# and 5 nothing is queued and the prepared file is untouched.
owner_note_queue() {
  [ "$#" -eq 2 ] || die "usage: owner-note-queue <lane checkout> <prepared note file>"
  local root="$1" f="$2" d id base rf pr held="" k lf trc n=0 state
  _on_is_lane "$root" || die "owner-note-queue: not a lane: $root"
  id="$("$JQ" -r '.id | strings' "$f" 2>/dev/null)" || id=""
  [[ "$id" =~ ^note-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}$ ]] || die "owner-note-queue: not a prepared note: $f"
  rf="$root/.supervisor/automate/$("$JQ" -r '.run_id // empty' "$root/.supervisor/lane.json" 2>/dev/null).md"
  base="$(bash "$(dirname "$0")/resolve-base-branch.sh" --repo "$root" </dev/null 2>/dev/null)" || base=""
  [ -n "$base" ] || { echo "unreadable the branch this lane merges into"; return 5; }
  while :; do
    if [ -e "$rf" ] && { [ ! -f "$rf" ] || [ ! -r "$rf" ]; }; then echo "unreadable the lane's run file"; exec 9>&-; return 5; fi
    pr=""; [ ! -e "$rf" ] || pr="$(_on_pr_of "$rf")"
    k="$(_on_repo_of "$root" "$pr")" || k=""
    [ -n "$k" ] || { echo "unreadable the lane's repository"; exec 9>&-; return 5; }
    [ "$k" != "$held" ] || break
    exec 9>&-; n=$((n + 1))
    [ "$n" -le 3 ] || { echo "busy the lane's pull request kept changing"; return 4; }
    lf="$(_ge_lock_file "${k%%$'\t'*}" "${k#*$'\t'}" "$base")" || { echo "unreadable the merge lock (no HOME)"; return 5; }
    trc=0; _ge_lock_take "$lf" || trc=$?
    case "$trc" in
      0) held="$k" ;;
      1) echo "busy a merge into $base is in progress"; return 4 ;;
      *) echo "unreadable the merge lock"; return 5 ;;
    esac
  done
  d="$(_on_dir "$root")"
  if [ -n "$pr" ]; then
    state=""
    if [ -f "$d/merged-pr" ] && [ "$(_on_pr_key "$(head -n 1 "$d/merged-pr" 2>/dev/null)")" = "$(_on_pr_key "$pr")" ]; then state=MERGED
    else state="$("$GH" pr view "$pr" --json state 2>/dev/null | "$JQ" -r '.state // empty' 2>/dev/null)" || state=""; fi
    case "$state" in
      OPEN|CLOSED) ;;
      MERGED) exec 9>&-; echo "merged $pr"; return 3 ;;
      *) exec 9>&-; echo "unreadable the state of $pr"; return 5 ;;
    esac
  fi
  if { mkdir -p "$d" && mv -f "$f" "$d/$id.json"; } 2>/dev/null && [ -f "$d/$id.json" ]; then
    exec 9>&-; echo "queued $d/$id.json"; return 0
  fi
  exec 9>&-; echo "unreadable the lane's note inbox"; return 5
}
