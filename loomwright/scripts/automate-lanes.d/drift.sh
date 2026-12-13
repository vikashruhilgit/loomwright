# automate-lanes.d/drift.sh — sourced by automate-lanes.sh (see its header). REQUIREMENT DRIFT: which version of a
# lane's requirement its Launch Pad save was planned from, compared with that requirement as it stands now. ONE
# reader, two callers: the coordinator's scope re-gate (scope.sh, lane-scope-check / lane-scope-decide) and the
# in-lane driver (automate-next-step.sh: the version line at the save, the drift check at every RUN entry). Neither
# caller normalizes or hashes a requirement itself.
#
# VERSION — `git hash-object --stdin` over the NORMALIZED requirement text, printed as its first 12 hex chars.
# _lanes_rd_norm drops, outside a closed code fence:
#   - everything from the first `<!-- loomwright:requirement-closeout -->` line (column 0; trailing blanks and a
#     trailing CR tolerated) to EOF — the close-out block;
#   - every column-0 `## Status:` line, and the `- **PR:** ` lines directly after one — the status heading rewrite
#     (requirement-heading.sh's req_heading_write writes one PR line per url under the heading);
#   - the blank lines left at the end (the close-out writer puts one before its sentinel).
# A close-out stamp or a status rewrite on the metadata branch is then not drift. Fences follow status_unfenced
# (automate-helpers.d/status-stamp.sh), the rule closeout's _unfenced_text / _co_stamped read with: a column-0 ```
# or ~~~ line toggles a fence, and a fence that never closes keeps its lines as ordinary text. A line inside a
# closed fence is CONTENT whatever it reads — a quoted sentinel or `## Status:` example counts, and is never cut.
# Every other byte counts.
#
# THE REFERENCE COPY. Branch mode on (`_lanes_meta_branch <lane>` prints <Y>): `git -C <lane> fetch` of origin's
# <Y> into the PRIVATE ref refs/loomwright/req-drift/<Y> — never FETCH_HEAD (--no-write-fetch-head), which
# lane-scope-decide serialize reads — then the blob at <item> on it. Branch mode off: the primary checkout's
# <primary>/<item>. An unknown mode, a failed fetch, a path missing on the branch or an unreadable file ⇒
# `unreadable` (fail CLOSED: never `same`).
# THE RECORDED VERSION. The last `## Progress` line `requirement version <v12> planned from <item>` of the current
# segment — after the last `picked ` or `scope re-gate released (revise` line, _lanes_sg_brief's segment rule
# (the driver writes it right after its pinned `launch-pad saved <brief>` line). None ⇒ `unrecorded`, which never
# equals a version: a brief saved before this reader existed asks once.
# ACCEPTED. A `scope re-gate released (continue — superseded requirement <old>..<new>)` line in the same segment
# whose EXACT pair equals this read's: the owner already chose Continue anyway for it. A different <new> is new drift.
# A version line may carry accepted pairs too (` — carried Continue anyway: <old>..<new>[ <old>..<new>…]`, CARRY below).
# CARRY. A re-pick that resumes a checkpointed (or died) Supervisor run starts a new segment, so the driver writes the
# save's record into it again: the version in force at the item's last `ran /autonomous` line (across its `picked`
# segments; a `launch-pad saved` or `scope re-gate released (revise` line starts a new plan and clears it — one after
# that `ran` line leaves nothing to carry, as it leaves no checkpoint to resume), plus the
# accepted pairs for that version (in force then, or recorded after it with no new plan since). lane-req-carry prints
# that ONE line — `requirement version <v12> planned from <item>`, with the carried-pairs suffix when there are any.
# When no version was recorded (a brief saved before versions were recorded, or a copy unreadable at the save) it
# prints `requirement version unrecorded planned from <item>` with the accepted `unrecorded..<new>` pairs as that
# suffix, or nothing when there are none: RUN then reads `unrecorded`. The recorded-version read takes that
# `unrecorded` line as no version plus its carried pairs, so an accepted pair is never asked again.
# THE ITEM. The lane's lane-table row (column 3, as lane-scope-check reads it), else the one `- [ ] <item>` line
# lane-create writes to <lane>/.supervisor/lane-backlog.md; it must be a repo-relative path without a `..` part.
#
# lane-req-drift <lane_dir>    READ-ONLY on the lane's work tree and run file (its one write is the private ref
#                              above), exit 0, ONE line:
#     same <v>                 the reference copy's version equals the recorded one
#     accepted <old>..<new>    they differ, and the segment records the owner's Continue anyway for this exact pair
#     drift <old>..<new>       they differ (<old> is `unrecorded` when the segment has no version line)
#     unreadable — <why>       <why> starts `requirement <item>` (or `requirement of <lane>` with no item)
# lane-req-version <lane_dir>  the lane's OWN copy's version (<lane_dir>/<item>), one line, exit 0; exit 1 with
#                              `automate-lanes: lane-req-version: unreadable — <why>` on stderr when it cannot be read.
# lane-req-carry <lane_dir> [--saved]  READ-ONLY: the CARRY line above (or nothing), exit 0; exit 1 when the lane has no
#                              item. --saved: the same line for the item's last SAVE instead of its last RUN (the
#                              version in force now, its accepted pairs since the save) — the driver's brief-resume
# All three exit 1 with one `automate-lanes: …` stderr line on usage or a directory that is not a lane (_lane_ctx).
# In-process callers run _lane_ctx, then _lanes_rd_check, and read RD_KIND / RD_OLD / RD_NEW / RD_WHY / RD_ITEM /
# RD_LINE.

RD_SENTINEL='<!-- loomwright:requirement-closeout -->'
RD_ACCEPT='scope re-gate released (continue — superseded requirement '
RD_CARRIED=' — carried Continue anyway: '

# _lanes_rd_norm <file|-> — the normalized requirement text (stdin with `-`)
_lanes_rd_norm() {
  env LC_ALL=C awk -v s="$RD_SENTINEL" '
    { L[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) if (L[i] ~ /^(```|~~~)/) {
        if (o) { for (j = o; j <= i; j++) F[j] = 1; o = 0 } else o = i
      }
      for (i = 1; i <= n; i++) {
        if (!(i in F)) {
          t = L[i]; sub(/[[:space:]]+$/, "", t)
          if (t == s) break
          if (L[i] ~ /^## Status:/) { st = 1; continue }
          if (st && index(L[i], "- **PR:** ") == 1) continue
        }
        st = 0; O[++m] = L[i]
      }
      while (m > 0 && O[m] ~ /^[[:space:]]*$/) m--
      for (i = 1; i <= m; i++) print O[i]
    }' "$1"
}

# _lanes_rd_hash — stdin's git blob id, its first 12 hex chars; 1 when git cannot hash it
_lanes_rd_hash() {
  local h
  h="$(git hash-object --stdin 2>/dev/null)" || return 1
  [[ "$h" =~ ^[0-9a-f]{12} ]] || return 1
  printf '%s\n' "${h:0:12}"
}

# _lanes_rd_version <file> — the version of a requirement file; 1 when it is not a readable file
_lanes_rd_version() {
  { [ -f "$1" ] && [ -r "$1" ]; } || return 1
  _lanes_rd_norm "$1" 2>/dev/null | _lanes_rd_hash
}

# _lanes_rd_item — after _lane_ctx: sets RD_ITEM (the lane's item); 1 with RD_WHY when there is none usable
_lanes_rd_item() {
  RD_ITEM="$(_lt_get "$LN_TABLE" "$LN_LANE" 3 2>/dev/null)"
  if [ -z "$RD_ITEM" ] || [ "$RD_ITEM" = - ]; then
    RD_ITEM="$(env LC_ALL=C awk '/^- \[[ xX]\] / { print substr($0, 7); exit }' "$LN_DIR/.supervisor/lane-backlog.md" 2>/dev/null)"
  fi
  RD_ITEM="${RD_ITEM#./}"
  if [ -z "$RD_ITEM" ]; then
    RD_WHY="requirement of $LN_LANE: no lane-table row and no .supervisor/lane-backlog.md item"; return 1
  fi
  case "/$RD_ITEM/" in
    //*|*/../*) RD_WHY="requirement $RD_ITEM: not a repo-relative path"; return 1 ;;
  esac
  return 0
}

# _lanes_rd_ref — after _lanes_rd_item: sets RD_NEW (the reference copy's version); 1 with RD_WHY when unreadable
_lanes_rd_ref() {
  local mb ref
  if ! mb="$(_lanes_meta_branch "$LN_DIR")"; then
    RD_WHY="requirement $RD_ITEM: the metadata mode is unknown (setup-memory.sh mode)"; return 1
  fi
  if [ -z "$mb" ]; then
    RD_NEW="$(_lanes_rd_version "$LN_PRIMARY/$RD_ITEM")" \
      || { RD_WHY="requirement $RD_ITEM: unreadable in the primary checkout"; return 1; }
    return 0
  fi
  ref="refs/loomwright/req-drift/$mb"
  if ! GIT_TERMINAL_PROMPT=0 git -C "$LN_DIR" fetch -q --no-write-fetch-head origin "+refs/heads/$mb:$ref" \
       </dev/null >/dev/null 2>&1; then
    RD_WHY="requirement $RD_ITEM: origin/$mb cannot be fetched"; return 1
  fi
  git -C "$LN_DIR" cat-file -e "$ref:$RD_ITEM" 2>/dev/null \
    || { RD_WHY="requirement $RD_ITEM: missing on origin/$mb"; return 1; }
  RD_NEW="$(git -C "$LN_DIR" cat-file blob "$ref:$RD_ITEM" 2>/dev/null | _lanes_rd_norm - 2>/dev/null | _lanes_rd_hash)" \
    || { RD_WHY="requirement $RD_ITEM: unreadable on origin/$mb"; return 1; }
}

# _lanes_rd_recorded <runfile> <new> — `<old><TAB><0|1>`: the segment's recorded version (`unrecorded` when none)
# and whether the segment accepted exactly <old>..<new>
_lanes_rd_recorded() {
  env LC_ALL=C awk -v acc="$RD_ACCEPT" -v rc="$RD_CARRIED" -v nw="$2" '
    /^## / { sec = $0; next }
    sec == "## Progress" && /^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-/) sub(/^[^ ]+ /, "", x)
      if (index(x, "picked ") == 1 || index(x, "scope re-gate released (revise") == 1) { v = ""; A = "" }
      else if (index(x, "requirement version ") == 1) {
        k = split(x, w, " ")
        if (k >= 5 && w[4] == "planned" && w[5] == "from" && ((w[3] ~ /^[0-9a-f]+$/ && length(w[3]) == 12) || w[3] == "unrecorded")) {
          v = (w[3] == "unrecorded" ? "" : w[3]); i = index(x, rc)
          if (i > 0) { n = split(substr(x, i + length(rc)), q, " "); for (j = 1; j <= n; j++) A = A "\n" q[j] "\n" }
        }
      }
      else if (index(x, acc) == 1) { p = substr(x, length(acc) + 1); sub(/\).*$/, "", p); A = A "\n" p "\n" } }
    END { old = (v == "" ? "unrecorded" : v); printf "%s\t%d\n", old, (index(A, "\n" old ".." nw "\n") > 0) }' "$1" 2>/dev/null \
    || printf 'unrecorded\t0\n'
}

# _lanes_rd_carry <runfile> <item> [saved] — the CARRY line (header), or nothing. With `saved`: the record of the
# item's LAST save rather than of its last RUN — the version in force now and the accepted pairs for it since that
# save (the driver's brief-resume, after a released scope hold, resumes a brief no RUN has started on)
_lanes_rd_carry() {
  env LC_ALL=C awk -v acc="$RD_ACCEPT" -v rc="$RD_CARRIED" -v it="$2" -v sv="${3:-}" '
    /^## / { sec = $0; next }
    sec == "## Progress" && /^- / { x = substr($0, 3); if (x ~ /^[0-9][0-9][0-9][0-9]-/) sub(/^[^ ]+ /, "", x)
      if (index(x, "picked ") == 1) { p = substr(x, 8); sub(/[ ;,].*/, "", p); sub(/^\.\//, "", p); cur = (p == it); next }
      if (!cur) next
      if (index(x, "launch-pad saved ") == 1 || index(x, "scope re-gate released (revise") == 1) { v = ""; A = ""; rv = ""; ran = 0 }
      else if (index(x, "requirement version ") == 1) {
        k = split(x, w, " ")
        if (k >= 5 && w[4] == "planned" && w[5] == "from" && ((w[3] ~ /^[0-9a-f]+$/ && length(w[3]) == 12) || w[3] == "unrecorded")) {
          u = (w[3] == "unrecorded" ? "" : w[3])
          if (u != v) A = ""
          v = u; i = index(x, rc)
          if (i > 0) { n = split(substr(x, i + length(rc)), q, " "); for (j = 1; j <= n; j++) A = A "\n" q[j] "\n" }
        }
      }
      else if (index(x, acc) == 1) { p = substr(x, length(acc) + 1); sub(/\).*$/, "", p); A = A "\n" p "\n" }
      else if (index(x, "ran /autonomous") == 1) { rv = v; rA = A; ran = 1 } }
    END {
      if (sv != "") { rv = v; rA = A; ran = 1 }
      if (!ran) exit
      pv = (rv == "" ? "unrecorded" : rv)
      n = split(v == rv ? A : rA, q, "\n"); o = ""
      for (j = 1; j <= n; j++)
        if (index(q[j], pv "..") == 1 && length(q[j]) == length(pv) + 14 && q[j] ~ /^([0-9a-f]+|unrecorded)\.\.[0-9a-f]+$/ && !(q[j] in D)) { D[q[j]] = 1; o = o " " q[j] }
      if (rv == "" && o == "") exit
      printf "requirement version %s planned from %s%s\n", pv, it, (o == "" ? "" : rc substr(o, 2)) }' "$1" 2>/dev/null
}

# _lanes_rd_check — after _lane_ctx: the ONE drift read. Sets RD_KIND (same | accepted | drift | unreadable),
# RD_OLD, RD_NEW, RD_WHY, RD_ITEM and RD_LINE (the line lane-req-drift prints).
_lanes_rd_check() {
  local r tab
  tab="$(printf '\t')"
  RD_KIND=""; RD_OLD=""; RD_NEW=""; RD_WHY=""; RD_LINE=""
  if _lanes_rd_item && _lanes_rd_ref; then
    r="$(_lanes_rd_recorded "$LN_DIR/.supervisor/automate/$LN_RUN.md" "$RD_NEW")"
    RD_OLD="${r%%"$tab"*}"
    [ -n "$RD_OLD" ] || RD_OLD=unrecorded
    if [ "$RD_OLD" = "$RD_NEW" ]; then RD_KIND=same; RD_LINE="same $RD_NEW"
    elif [ "${r#*"$tab"}" = 1 ]; then RD_KIND=accepted; RD_LINE="accepted $RD_OLD..$RD_NEW"
    else RD_KIND=drift; RD_LINE="drift $RD_OLD..$RD_NEW"; fi
  else
    RD_KIND=unreadable; RD_LINE="unreadable — $RD_WHY"
  fi
}

lanes_req_drift() {
  [ "$#" -eq 1 ] || die "lane-req-drift: usage: lane-req-drift <lane_dir>"
  _lane_ctx "$1" || die "lane-req-drift: not a lane: $1"
  _lanes_rd_check
  printf '%s\n' "$RD_LINE"
}

lanes_req_version() {
  local v
  [ "$#" -eq 1 ] || die "lane-req-version: usage: lane-req-version <lane_dir>"
  _lane_ctx "$1" || die "lane-req-version: not a lane: $1"
  _lanes_rd_item || die "lane-req-version: unreadable — $RD_WHY"
  v="$(_lanes_rd_version "$LN_DIR/$RD_ITEM")" || die "lane-req-version: unreadable — requirement $RD_ITEM: unreadable in the lane"
  printf '%s\n' "$v"
}

lanes_req_carry() {
  local sv=""
  [ "$#" -eq 2 ] && [ "$2" = --saved ] && { sv=saved; set -- "$1"; }
  [ "$#" -eq 1 ] || die "lane-req-carry: usage: lane-req-carry <lane_dir> [--saved]"
  _lane_ctx "$1" || die "lane-req-carry: not a lane: $1"
  _lanes_rd_item || die "lane-req-carry: unreadable — $RD_WHY"
  _lanes_rd_carry "$LN_DIR/.supervisor/automate/$LN_RUN.md" "$RD_ITEM" "$sv"
  return 0
}
