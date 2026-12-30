# --help usage (the `#:  ` lines): this family's segment of automate-helpers.sh --help, assembled
# by the dispatcher's _ah_usage in _AH_HELP_SEGMENTS order; fixture: fixtures/automate-helpers-help/elsewhere.golden.
#:  queue-elsewhere  <runfile> [--item <item>] [--apply] [--root <checkout>]  # §6 step 1 PICK / §14 step 4: what do this checkout's OTHER runs say about each `- [ ]` item? One `<clear|done|building|waits|unsure|lane><TAB><item><TAB><run|-><TAB><pr|-><TAB><reason>` line each, then `next<TAB><first item to build>` or `next<TAB>-<TAB>held|empty`. Read-only; --apply checks a proven `done` item off (`# skipped: done in <run>, PR <n>`) and writes one `elsewhere: …` ## Progress line per item it skips, holds or cannot judge
#:  requirement-version <file>                          # the 12-hex version of a requirement's own text (its `## Status:` stamps and close-out block left out); exit 1 when unreadable
#:  finish-record    <runfile> <item> <pr_url> [<requirement file>]  # appends `closeout record: <item> — PR <n> — requirement version <v>` (closeout and the lanes' close-out call it when they finish an item)

# --------------------------------------------------------------------------- #
# elsewhere — one item, several runs. The one reader of "did another run of this checkout finish this item,
# or is one building it right now?". Two users: `automate-queue.sh add` (its already_done / in_other_run
# refusals read ew_index) and `queue-elsewhere` (the pick, plan-waves, lane-create). Sourced by both, so nothing
# at file level may run or need another family; queue_elsewhere alone uses the runfile.sh and plan-waves.sh readers.
#
# IDENTITY: the same repo-relative path in a `## Queue` of the same checkout. A row that shares only a name is
# another item.
# DONE needs proof that THIS text was finished: a `closeout record:` line (finish-record) in a run whose own row for
# the item is checked off, or a `## Status: done` close-out block in the requirement carrying `- **Requirement
# version:**` while no other run still holds the item (a stamp can precede the merge) — and in both cases the recorded
# version equals the text's version now. A row checked off by hand, a skipped / abandoned row, a bare done stamp, a
# done_with_escalation stamp (written at a park, before the merge), or a finish recorded without a version proves
# nothing about today's text: `unsure`.
# BUILDING: an unfinished run whose `## Current` names the item with its row still unchecked (not a `no_pr_stop`, not a
# `failed` item with no PR), or an unfinished --parallel run with a lane on it that is not removed or abandoned.
# When this run's `## Current` names the item too, the run with the smaller id keeps it, so two runs can never wait
# for each other; a claim with a PR, or a lane, always keeps it.
# UNSURE is the fail-safe answer (an unreadable run file, no version to compare): the item is built as before and the
# run file says why. No GitHub call: a claim whose PR merged stays `building` until a close-out records it
# (closeout-others does that at every start and --resume).
# --------------------------------------------------------------------------- #

# ew_version <file> — the first 12 hex of the git blob id of the requirement's own text. Dropped, outside closed code
# fences: every `## Status:` line and close-out sentinel, the `- **Completed|Brief|PR|Owed|Requirement version:**`
# lines right under one, and trailing blank lines. Unlike the lane drift reader (automate-lanes.d/drift.sh) it never
# cuts to the end of the file: text added below a stamp is a change.
ew_version() {
  local h
  { [ -f "$1" ] && [ -r "$1" ]; } || return 1
  h="$(env LC_ALL=C awk '
    { L[++n] = $0 }
    END {
      for (i = 1; i <= n; i++) if (L[i] ~ /^(```|~~~)/) { if (o) { for (j = o; j <= i; j++) F[j] = 1; o = 0 } else o = i }
      for (i = 1; i <= n; i++) {
        t = L[i]; sub(/[[:space:]]+$/, "", t)
        if (!(i in F)) {
          if (t == "<!-- loomwright:requirement-closeout -->" || L[i] ~ /^## Status:/) { b = 1; continue }
          if (b && t ~ /^- \*\*(Completed|Brief|PR|Owed|Requirement version):\*\*/) continue
        }
        b = 0; O[++m] = L[i]
      }
      while (m > 0 && O[m] ~ /^[[:space:]]*$/) m--
      for (i = 1; i <= m; i++) print O[i]
    }' "$1" 2>/dev/null | git hash-object --stdin 2>/dev/null)" || return 1
  [[ "$h" =~ ^[0-9a-f]{12} ]] || return 1
  printf '%s\n' "${h:0:12}"
}

# ew_stamp <file> — `<version|->\t<pr number|->\t<done|done_with_escalation>` of the requirement's last done close-out
# block; nothing without one.
# Needs status_unfenced (status-stamp.sh).
ew_stamp() {
  awk 'BEGIN { s = "<!-- loomwright:requirement-closeout -->" }
    { t = $0; sub(/[[:space:]]+$/, "", t) }
    t == s { a = 1; b = 0; next }
    a && t ~ /^## Status:[[:space:]]*done(_with_escalation)?$/ { a = 0; b = 1; f = 1; v = "-"; p = "-"; w = t; sub(/^## Status:[[:space:]]*/, "", w); next }
    { a = 0 }
    b && index(t, "- **Requirement version:** ") == 1 { v = substr(t, 28); next }
    b && index(t, "- **PR:** ") == 1 { x = t; if (p == "-" && sub(/^.*\/pull\//, "", x) && x ~ /^[0-9]+$/) p = x; next }
    b && t !~ /^- \*\*/ { b = 0 }
    END { if (f) printf "%s\t%s\t%s\n", v, p, w }' <<<"$(status_unfenced "$1")" 2>/dev/null
}

# ew_rows <runfile> — one `<mark>\t<path>` per ## Queue row: x (checked off), s (checked off `# skipped:` /
# `# abandoned:`) or a space (to do); the path without its trailing `# …` comment.
ew_rows() {
  awk -v OFS='\t' '
    /^## / { q = ($0 == "## Queue" || index($0, "## Queue ") == 1 || index($0, "## Queue:") == 1); next }
    q && /^- \[[ xX]\] / { m = substr($0, 4, 1); p = substr($0, 7); c = ""
      if (match(p, /[[:space:]]+#/)) { c = substr(p, RSTART); p = substr(p, 1, RSTART - 1) }
      sub(/[[:space:]]+$/, "", p)
      if (m != " ") m = (c ~ /# *(skipped|abandoned)/) ? "s" : "x"
      print m, p }' "$1" 2>/dev/null
}

# ew_claim <runfile> — `<item>\t<pr number|->` when the run's `## Current` holds an item it has not finished.
ew_claim() {
  awk '
    /^## Status:/ && !st { st = $0; sub(/^## Status:[[:space:]]*/, "", st); sub(/[[:space:]].*$/, "", st) }
    /^## / { c = ($0 == "## Current" || index($0, "## Current ") == 1); next }
    c && !got && index($0, "- item: ") == 1 { got = 1; n = split(substr($0, 3), f, / \| /)
      for (i = 1; i <= n; i++) { k = f[i]; sub(/: .*$/, "", k); v = f[i]; sub(/^[^:]*: */, "", v); V[k] = v } }
    c && index($0, "- pause_reason: ") == 1 { w = substr($0, 17); sub(/[[:space:]].*$/, "", w) }
    END { p = V["pr"]; if (!sub(/^.*\/pull\//, "", p) || p !~ /^[0-9]+$/) p = "-"
      if (st == "done" || V["item"] == "" || V["item"] == "null" || V["status"] == "done" || w == "no_pr_stop") exit
      if (V["status"] == "failed" && p == "-") exit
      printf "%s\t%s\n", V["item"], p }' "$1" 2>/dev/null
}

# ew_index <root> <own runfile> <items file, one path per line> — what the OTHER run files of <root> say, tab-separated:
#   · row <run> <x|s|space> <item> <open|done>    a ## Queue row (open: that run's ## Status is not done)
#   · claim <run> <item> <pr|-> <lane|->          an unchecked item it is building
#   · record <run> <item> <pr> <version>          a `closeout record:` line
#   · unreadable <run>                            a run file that cannot be read
# This run's own lanes' files (`<own>-L<n>.md`) are not another run. The caller defines is_run_file.
ew_index() {
  local root="$1" own="$2" items="$3" d="$1/.supervisor/automate" f run oid lane
  oid="$(basename "$own" .md)"
  for f in "$d"/*.md; do
    [ -f "$f" ] && [ "$f" != "$own" ] || continue
    run="$(basename "$f" .md)"
    case "$run" in "$oid"-L[0-9]|"$oid"-L[0-9][0-9]) continue ;; esac
    if [ ! -r "$f" ]; then printf 'unreadable\t%s\n' "$run"; continue; fi
    grep -qF -f "$items" "$f" 2>/dev/null && is_run_file "$f" || continue
    lane=0; case "$run" in *-L[0-9]|*-L[0-9][0-9]) lane=1 ;; esac
    { ew_rows "$f" | sed 's/^/R	/'; [ "$lane" = 1 ] || ew_claim "$f" | sed 's/^/C	/'; } \
      | EW_ITEMS="$items" EW_RUN="$run" EW_ST="$(awk '/^## Status:/ { v = $0; sub(/^## Status:[[:space:]]*/, "", v); sub(/[[:space:]].*$/, "", v); print v; exit }' "$f")" \
        awk -F'\t' -v OFS='\t' 'BEGIN { r = ENVIRON["EW_RUN"]; st = (ENVIRON["EW_ST"] == "done") ? "done" : "open"
            while ((getline l < ENVIRON["EW_ITEMS"]) > 0) W[l] = 1 }
          $1 == "R" && ($3 in W) { print "row", r, $2, $3, st; if (!($3 in M)) M[$3] = $2; next }
          $1 == "C" && ($2 in W) && M[$2] == " " { print "claim", r, $2, $3, "-" }'
    awk -v r="$run" -v OFS='\t' '
      /^- / && (i = index($0, "closeout record: ")) { l = substr($0, i + 17)
        if (match(l, / — PR [0-9]+ — requirement version [0-9a-f]+$/)) {
          it = substr(l, 1, RSTART - 1); t = substr(l, RSTART); sub(/^ — PR /, "", t); p = t; sub(/ .*$/, "", p); sub(/^.* /, "", t)
          print "record", r, it, p, t } }' "$f"
  done
  for f in "$d"/*.lanes; do
    [ -f "$f" ] || continue
    run="$(basename "$f" .lanes)"; [ "$run" != "$oid" ] || continue
    if [ ! -r "$f" ]; then printf 'unreadable\t%s\n' "$run"; continue; fi
    grep -qF -f "$items" "$f" 2>/dev/null && is_run_file "$d/$run.md" || continue
    awk -F'\t' -v OFS='\t' -v r="$run" '$1 ~ /^L[0-9][0-9]?$/ && $8 != "removed" && $8 != "abandoned" { print "lane", r, $3, "-", $1 }' "$f"
  done
}

# ew_verdict <root> <own runfile> <item> <index file> — sets EW_V (clear|done|building|unsure), EW_RUN, EW_PR, EW_WHY.
ew_verdict() {
  local root="$1" own="$2" it="$3" ix="$4" f="$1/$3" cur r p v sv="" sp="-" sw="" oid mine=0 hit
  EW_V=clear; EW_RUN="-"; EW_PR="-"; EW_WHY=""
  [ -f "$f" ] || return 0
  oid="$(basename "$own" .md)"
  cur="$(ew_version "$f")" || cur=""
  # finished: a record of a run whose own row is checked off, then the requirement's own stamp
  hit="$(EW_I="$it" EW_C="$cur" awk -F'\t' '
    $1 == "row" && $4 == ENVIRON["EW_I"] && $3 == "x" { X[$2] = 1; if (first == "") first = $2 }
    $1 == "record" && $3 == ENVIRON["EW_I"] { n++; R[n] = $2; P[n] = $4; V[n] = $5 }
    END { for (i = 1; i <= n; i++) if ((R[i] in X) && ENVIRON["EW_C"] != "" && V[i] == ENVIRON["EW_C"]) { print "same\t" R[i] "\t" P[i]; exit }
      for (i = n; i >= 1; i--) if (R[i] in X) { print "other\t" R[i] "\t" P[i]; exit }
      if (first != "") print "bare\t" first "\t-" }' "$ix")"
  IFS=$'\t' read -r v r p <<<"$hit"
  r="$(sed 's/-L[0-9][0-9]*$//' <<<"${r:-}")"
  if [ "$v" = same ]; then EW_V=done; EW_RUN="$r"; EW_PR="$p"; EW_WHY="done in $r, PR $p"; return 0; fi
  # being built
  [ "$(ew_claim "$own" | cut -f1)" = "$it" ] && mine=1
  hit="$(EW_I="$it" EW_O="$oid" awk -F'\t' -v mine="$mine" '
    $1 == "row" && $4 == ENVIRON["EW_I"] && $3 == " " && $5 == "open" { open[$2] = 1; next }
    ($1 == "claim" || $1 == "lane") && $3 == ENVIRON["EW_I"] && ($2 in open) {
      if ($1 == "claim" && $4 == "-" && mine == 1 && $2 > ENVIRON["EW_O"]) next
      print $2 "\t" $4; exit }' "$ix")"
  if [ -n "$hit" ]; then
    EW_V=building; EW_RUN="${hit%%$'\t'*}"; EW_PR="${hit#*$'\t'}"; EW_WHY="being built in $EW_RUN"
    [ "$EW_PR" = - ] || EW_WHY="$EW_WHY, PR $EW_PR"
    return 0
  fi
  # the requirement's own stamp, read AFTER the claims: it can be written while the PR is still open, so a run that
  # holds the item wins over it. done_with_escalation is written at a park, before any merge: never proof by itself.
  IFS=$'\t' read -r sv sp sw <<<"$(ew_stamp "$f")"
  if [ "$sw" = done ] && [ "$sv" != - ] && [ "$sv" = "$cur" ]; then
    EW_V=done; EW_RUN="${r:--}"; EW_PR="$sp"; EW_WHY="stamped done"; [ -z "$r" ] || EW_WHY="done in $r"
    [ "$sp" = - ] || EW_WHY="$EW_WHY, PR $sp"
    return 0
  fi
  # a finish that proves nothing about today's text
  if ! _ew_abandoned "$f"; then
    if [ "$v" = other ] || { [ "$sw" = done ] && [ "$sv" != - ]; }; then
      EW_V=unsure; EW_RUN="${r:--}"; EW_PR="${p:-$sp}"; [ "$v" = other ] || EW_PR="$sp"
      if [ -n "$cur" ]; then EW_WHY="its text changed after it was finished${r:+ in $r}"; else EW_WHY="its text could not be compared with the one finished${r:+ in $r}"; fi
      [ "$EW_PR" = - ] || EW_WHY="$EW_WHY (PR $EW_PR)"
      return 0
    elif [ "$v" = bare ] || status_is_done "$f"; then
      EW_V=unsure; EW_RUN="${r:--}"; EW_PR="${sp:--}"
      EW_WHY="${r:+$r checked it off}"; [ -n "$EW_WHY" ] || EW_WHY="it is stamped done"
      if [ -z "$r" ] && [ "$sw" = done_with_escalation ]; then
        EW_WHY="it is stamped done_with_escalation, but no close-out recorded its PR as merged"
        [ "$EW_PR" = - ] || EW_WHY="$EW_WHY (PR $EW_PR)"
      else EW_WHY="$EW_WHY, but no record says which text was finished"; fi
      return 0
    fi
  fi
  r="$(awk -F'\t' '$1 == "unreadable" { print $2; exit }' "$ix")"
  [ -z "$r" ] || { EW_V=unsure; EW_RUN="$r"; EW_WHY="the run file of $r cannot be read"; }
  return 0
}
_ew_abandoned() { awk 'index($0, "## Status:") == 1 && index($0, "done_with_escalation — ABANDONED") { f = 1 } END { exit f ? 0 : 1 }' "$1" 2>/dev/null; }

# _ew_run_root <runfile> — the checkout whose .supervisor/automate/ holds the run file (physical), else 1.
_ew_run_root() {
  local d; d="$(cd "$(dirname "$1")" 2>/dev/null && pwd -P)" || return 1
  case "$d" in */.supervisor/automate) printf '%s\n' "${d%/.supervisor/automate}" ;; *) return 1 ;; esac
}

# _ew_judge <root> <own runfile> <items file> <tmp dir> — `<verdict>\t<item>\t<run>\t<pr>\t<reason>` per item, the
# `waits` pass included: an item whose stated `## Depends on` names a held item is held with it (a missing section
# states nothing, as at every sequential pick).
_ew_judge() {
  local root="$1" own="$2" items="$3" t="$4" it v r p w a b id changed=1
  ew_index "$root" "$own" "$items" > "$t/ix"
  : > "$t/v"
  while IFS= read -r it; do
    [ -n "$it" ] || continue
    ew_verdict "$root" "$own" "$it" "$t/ix"
    # a lane of THIS run has it: that lane finishes it, whatever another run says
    if [ -f "${own%.md}.lanes" ] && EW_I="$it" awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ && $3 == ENVIRON["EW_I"] && $8 != "removed" && $8 != "abandoned" { f = 1 } END { exit !f }' "${own%.md}.lanes"; then
      EW_V=lane; EW_RUN="-"; EW_PR="-"; EW_WHY="a lane of this run has it"
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$EW_V" "$it" "$EW_RUN" "$EW_PR" "$EW_WHY" >> "$t/v"
  done < "$items"
  while [ "$changed" = 1 ]; do
    changed=0
    grep -qE '^(building|waits)	' "$t/v" || break
    while IFS=$'\t' read -r v it r p w; do
      case "$v" in clear|unsure) ;; *) continue ;; esac
      [ -f "$root/$it" ] || continue
      a="$(_pw_abs "$root/$it")" || continue
      while IFS= read -r id; do
        case "$id" in missing|none|"") continue ;; esac
        b="$(_pw_resolve_dep "$a" "$id" 2>/dev/null)" || continue
        case "$b" in "$root"/*) b="${b#"$root"/}" ;; *) continue ;; esac
        r="$(EW_B="$b" awk -F'\t' '($1 == "building" || $1 == "waits") && $2 == ENVIRON["EW_B"] { print $3; exit }' "$t/v")"
        [ -n "$r" ] || continue
        EW_I="$it" EW_R="$r" EW_W="needs $b, which is not finished in $r yet" awk -F'\t' -v OFS='\t' '
          $2 == ENVIRON["EW_I"] { print "waits", $2, ENVIRON["EW_R"], "-", ENVIRON["EW_W"]; next } { print }' "$t/v" > "$t/v2" && mv -f "$t/v2" "$t/v"
        changed=1; break
      done <<<"$(_pw_depends "$root/$it")"
      [ "$changed" = 0 ] || break
    done < "$t/v"
  done
  cat "$t/v"
}

# _ew_note <runfile> <text> — one `<ts> elsewhere: <text>` Progress line, never the same text twice.
_ew_note() {
  EW_T=" elsewhere: $2" awk '/^- / { n = length($0) - length(ENVIRON["EW_T"]); if (n > 0 && substr($0, n + 1) == ENVIRON["EW_T"]) { f = 1; exit } } END { exit f ? 0 : 1 }' "$1" \
    || ( progress_append "$1" "$(date -u +%Y-%m-%dT%H:%M:%SZ) elsewhere: $2" )
}

queue_elsewhere() {
  local rf="" root="" only="" apply=0 own t v it r p w next="" held=0 rc=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --apply) apply=1; shift ;;
      --item) [ -n "${2:-}" ] || die "queue-elsewhere: --item needs a value"; only="$2"; shift 2 ;;
      --root) [ -n "${2:-}" ] || die "queue-elsewhere: --root needs a checkout path"; root="$2"; shift 2 ;;
      -*) die "queue-elsewhere: unknown option $1" ;;
      *) [ -z "$rf" ] || die "queue-elsewhere: one run file"; rf="$1"; shift ;;
    esac
  done
  [ -n "$rf" ] && [ -f "$rf" ] || die "usage: queue-elsewhere <runfile> [--item <item>] [--apply] [--root <checkout>]"
  is_run_file "$rf" || die "queue-elsewhere: $rf is not a run file"
  [ "$apply" = 0 ] || [ -z "$only" ] || die "queue-elsewhere: --item is read-only, never with --apply"
  own="$(_pw_abs "$rf")" || die "queue-elsewhere: $rf cannot be resolved"
  if [ -n "$root" ]; then root="$(cd "$root" 2>/dev/null && pwd -P)" || die "queue-elsewhere: --root is not a directory"
  else root="$(_ew_run_root "$rf")" || die "queue-elsewhere: $rf is not under a .supervisor/automate/ (pass --root)"; fi
  t="$(mktemp -d)" || die "queue-elsewhere: mktemp failed"; _EW_TMP="$t"
  trap 'rm -rf "$_EW_TMP"' EXIT   # a global: the trap runs after this function is gone
  if [ -n "$only" ]; then printf '%s\n' "$only" > "$t/items"
  else ew_rows "$rf" | awk -F'\t' '$1 == " " { print $2 }' > "$t/items"; fi
  if [ -s "$t/items" ]; then _ew_judge "$root" "$own" "$t/items" "$t" > "$t/out"; else : > "$t/out"; fi
  while IFS=$'\t' read -r v it r p w; do
    if [ "$apply" = 1 ]; then
      case "$v" in
        done)
          # the line first: a stop between the two writes repeats the check-off, never loses its reason
          if _ew_note "$rf" "skipped $it — $w; nothing planned or built" \
            && ( queue_checkoff "$rf" "$it" "$w" skipped ) && ! ew_rows "$rf" | EW_I="$it" awk -F'\t' '$1 == " " && $2 == ENVIRON["EW_I"] { f = 1 } END { exit !f }'; then :
          else v=unsure; w="$w, but its Queue row could not be checked off"; rc=1; fi ;;
        building) _ew_note "$rf" "$it held — $w; the next item goes first, this one is checked again at every pick" || rc=1 ;;
        waits) _ew_note "$rf" "$it held — $w" || rc=1 ;;
      esac
      [ "$v" != unsure ] || _ew_note "$rf" "$it not skipped — $w; it is built as usual" || rc=1
    fi
    case "$v" in clear|unsure) [ -n "$next" ] || next="$it" ;; building|waits) held=1 ;; esac
    printf '%s\t%s\t%s\t%s\t%s\n' "$v" "$it" "$r" "$p" "$w"
  done < "$t/out"
  if [ -n "$next" ]; then printf 'next\t%s\n' "$next"
  elif [ "$held" = 1 ]; then printf 'next\t-\theld\n'
  else printf 'next\t-\tempty\n'; fi
  return "$rc"
}

requirement_version() { [ "$#" -eq 1 ] || die "usage: requirement-version <file>"; ew_version "$1"; }

# finish-record — fail-SAFE for its callers: no PR number or no version ⇒ nothing written, said on stderr, exit 1.
finish_record() {
  local rf="${1:-}" it="${2:-}" pr="${3:-}" f="${4:-${2:-}}" v
  [ -n "$rf" ] && [ -n "$it" ] || die "usage: finish-record <runfile> <item> <pr_url> [<requirement file>]"
  pr="${pr##*/pull/}"
  case "$pr" in ''|*[!0-9]*) echo "finish-record: no PR number for $it; nothing recorded" >&2; return 1 ;; esac
  v="$(ew_version "$f")" || { echo "finish-record: $f has no readable version; nothing recorded" >&2; return 1; }
  progress_append "$rf" "$(date -u +%Y-%m-%dT%H:%M:%SZ) closeout record: $it — PR $pr — requirement version $v"
}
