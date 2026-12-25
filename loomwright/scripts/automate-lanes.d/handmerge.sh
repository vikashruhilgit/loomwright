# ==================================================================================================
# handmerge.sh — a lane whose PR the owner merged by hand, outside the run, while the lane was parked
# `escalated` / `failed` / `drain_died` or its process had died (`died` / `stalled` / `lost_to_reset`).
# lane-status reads such a lane `merged` (status-read.sh); fleet-closeout routes it through _lanes_hm_gate
# below, then closes it out through the ONE sanctioned close-out path, `lane-convert-ready <lane_dir>
# --hand-merged` (remove.sh), whose hand-merged phase runs _lanes_hm_prepare before closeout.
#
# The merged-head check (_lanes_hm_check) is closeout's own read: `gh pr view <pr> --json
# headRefName,headRefOid` (the shape closeout.sh's _co_pr_head reads) and the ancestor test closeout-settle's
# branch probe makes (the lane branch tip reachable from the merged headRefOid), as `git rev-list
# <headRefOid>..<tip>` in the lane clone. A merged head the clone does not hold (the owner clicked "Update
# branch", so it is a merge commit past the lane's tip) is first fetched by the PR's own ref (_lanes_hm_fetch).
# Commits left out, or a merged head still not in the clone ⇒
# the lane is HELD, never closed: the hold marker `<lanes_root>/<lane>.handmerge-hold` (line 1 the reason
# lane-status and fleet-closeout name; then `<key>\t<value>` rows) and the owner question AUT-MERGED, answered
# by `lane-handmerge-decide <lane_dir> close|keep`, which records `<lanes_root>/<lane>.handmerge-decision`.
# Both markers sit in the lanes root beside `<lane>.died`, never inside the lane. A transient gh failure,
# or a PR that no longer reads MERGED, is a wait (fail toward waiting, never toward close-out). Nothing here
# merges or pushes: the salvage of a `close` is a local, verified `git bundle` under
# `<primary>-lanes/<parent>/salvage/`.

# _lanes_hm_field <marker> <key> — the value of a `<key>\t<value>` row, or nothing.
_lanes_hm_field() { [ -f "$1" ] && awk -F'\t' -v k="$2" 'NR > 1 && $1 == k { print $2; exit }' "$1" 2>/dev/null; }

# _lanes_hm_reason <lanes_root> <lane> — lane-status's reason for a HELD or KEPT hand-merged lane, or
# nothing (the caller then names the plain hand-merged reason).
_lanes_hm_reason() {
  local h="$1/$2.handmerge-hold" d="$1/$2.handmerge-decision"
  if [ "$(_lanes_hm_field "$d" decision)" = keep ]; then
    printf 'kept open by the owner (AUT-MERGED); to close it out after all: lane-handmerge-decide %s close' "$(_lanes_hm_field "$d" dir)"
  elif [ -f "$h" ]; then head -1 "$h" 2>/dev/null | cut -c1-400; fi
}

# _lanes_hm_kind <lane-status state> <reason> <lanes_root> <lane> — lane-status JSON's `hand_merged`: for a
# `merged` lane that is hand-merged, `kept` (the owner's AUT-MERGED keep), `held` (the AUT-MERGED hold is
# open) or `closing` (the next fleet-closeout closes it out); nothing otherwise (a READY lane's merge, or any
# other state). `held` / `kept` are NOT landed: readers (the wave view, the /lanes pane) must not count them.
_lanes_hm_kind() {
  [ "$1" = merged ] && [ -n "$(_lanes_hm_was "$2" "$3" "$4")" ] || return 0
  if [ "$(_lanes_hm_field "$3/$4.handmerge-decision" decision)" = keep ]; then printf kept
  elif [ -f "$3/$4.handmerge-hold" ]; then printf held
  else printf closing; fi
}

# _lanes_hm_was <lane-status reason> <lanes_root> <lane> — what the lane was when its PR merged by hand:
# `parked <park>` or `<died|stalled|lost_to_reset>`; nothing for a lane that is not hand-merged (a READY
# lane's merge). Read from status-read.sh's reason, else from a hold / decision marker.
_lanes_hm_was() {
  local w
  case "$1" in
    "PR merged outside the run while parked "*" — "*) w="${1#PR merged outside the run while parked }"; printf 'parked %s' "${w%% — *}"; return 0 ;;
    "PR merged outside the run while the lane was "*" — "*) w="${1#PR merged outside the run while the lane was }"; printf '%s' "${w%% — *}"; return 0 ;;
  esac
  w="$(_lanes_hm_field "$2/$3.handmerge-hold" was)"; [ -n "$w" ] || w="$(_lanes_hm_field "$2/$3.handmerge-decision" was)"
  printf '%s' "$w"
}

# _lanes_hm_pr <lane_dir> <lanes_root> <lane> <runfile> <run-file PR> — the run file's PR, else the PR
# adoptable from its `## Current` `branch:`, or, when it names no branch either, from the branch checked out in
# the lane clone (phase.sh _lanes_checked_out_branch: never the base or a detached HEAD) — _lanes_live_pr: the
# newest PR whose head is that branch, opened at or after the pick, the one PR reader lane-status already uses —
# else nothing. The checked-out branch covers a PR opened outside the lane's driver, which never reached the run
# file (run automate-2026-12-17-202218, L31: merged by the owner, `stalled` until then and for good after it).
_lanes_hm_pr() {
  local br row
  case "${5:-}" in ''|-|null) ;; *) printf '%s' "$5"; return 0 ;; esac
  br="$(_lanes_runfile_branch "$4")"; [ -n "$br" ] || br="$(_lanes_checked_out_branch "$1")"
  [ -n "$br" ] || return 0
  row="$(_lanes_live_pr "$1" "$2" "$3" "$br" "$(_lanes_pick_ts "$4")")"
  case "$row" in https://*) printf '%s' "${row%%"$(printf '\t')"*}" ;; esac
}

# _lanes_hm_fetch <lane_dir> <pr> — bring the PR's head commit into the lane clone: `git fetch origin
# refs/pull/<n>/head`, which moves no branch and no remote-tracking ref and still answers once the head branch is
# deleted. closeout and closeout-settle read the same clone, so they can then judge the branch too. Best effort:
# the caller re-checks for the exact merged head, so a failed fetch or another repository's PR <n> proves nothing.
_lanes_hm_fetch() {
  local n="${2##*/pull/}"
  case "$2" in */pull/*) ;; *) return 0 ;; esac
  case "$n" in ''|*[!0-9]*) return 0 ;; esac
  GIT_TERMINAL_PROMPT=0 git -C "$1" fetch -q --no-tags origin "refs/pull/$n/head" >/dev/null 2>&1 </dev/null || true
}

# _lanes_hm_check <lane_dir> <pr> — the merged-head check. Sets HM_STATE: `wait` (the PR does not re-read
# MERGED, or its head is unreadable — HM_WHY says which), `ok` (nothing of the head branch is left out; also
# when the lane holds no local head branch), `left` (HM_LEFT: the left-out shas, HM_N of them) or `unreadable`
# (the merged head is not a commit of the lane clone, even after _lanes_hm_fetch, so the left-out commits cannot be counted). HM_REF /
# HM_OID: the PR's head branch / merged head; HM_TIP: the lane's local tip of HM_REF.
_lanes_hm_check() {
  local path="$1" pr="$2" st view
  HM_STATE=wait; HM_WHY=""; HM_REF=""; HM_OID=""; HM_TIP=""; HM_LEFT=""; HM_N=0
  st="$(bash "$HELPERS" reconcile-item "$pr" merged 2>/dev/null | head -1)"
  [ "$st" = merged ] || { HM_WHY="$pr reads ${st:-unreadable}, not merged"; return 0; }
  view="$(cd "$path" 2>/dev/null && "$LANES_GH" pr view "$pr" --json headRefName,headRefOid 2>/dev/null </dev/null)" \
    || { HM_WHY="gh pr view $pr failed, so the merged head is unknown"; return 0; }
  HM_REF="$(jq -r '.headRefName // empty' <<<"$view" 2>/dev/null)"; HM_OID="$(jq -r '.headRefOid // empty' <<<"$view" 2>/dev/null)"
  [ -n "$HM_REF" ] && [ -n "$HM_OID" ] || { HM_WHY="gh pr view $pr gave no head branch / merged head"; return 0; }
  case "$HM_OID" in *[!0-9a-f]*) HM_WHY="gh pr view $pr gave a malformed merged head"; return 0 ;; esac
  HM_TIP="$(git -C "$path" rev-parse -q --verify "refs/heads/$HM_REF^{commit}" 2>/dev/null)" || { HM_TIP=""; HM_STATE=ok; return 0; }
  git -C "$path" cat-file -e "$HM_OID^{commit}" 2>/dev/null ||
    _lanes_hm_fetch "$path" "$pr"
  git -C "$path" cat-file -e "$HM_OID^{commit}" 2>/dev/null || { HM_STATE=unreadable; return 0; }
  HM_LEFT="$(git -C "$path" rev-list "$HM_OID..$HM_TIP" 2>/dev/null)" || { HM_STATE=unreadable; return 0; }
  HM_LEFT="$(printf '%s\n' "$HM_LEFT" | sed '/^$/d' | tr '\n' ' ' | sed 's/ $//')"
  HM_N="$(printf '%s\n' $HM_LEFT | grep -c .)"
  if [ -z "$HM_LEFT" ]; then HM_STATE=ok; else HM_STATE=left; fi
}

# _lanes_hm_covered <decision marker> <lane_dir> — 0 when the owner's recorded `close` covers what
# _lanes_hm_check just found: the same head branch, merged head and local tip as when the decision was
# taken (so the same left-out set), and — when it salvaged commits — its bundle unchanged (cksum) and
# `git bundle verify` passing in the lane clone. Anything else ⇒ 1 (the hold stands — fail CLOSED).
_lanes_hm_covered() {
  local d="$1" path="$2"
  [ "$(_lanes_hm_field "$d" decision)" = close ] || return 1
  [ "$(_lanes_hm_field "$d" branch)" = "$HM_REF" ] && [ "$(_lanes_hm_field "$d" oid)" = "$HM_OID" ] \
    && [ "$(_lanes_hm_field "$d" tip)" = "$HM_TIP" ] || return 1
  _lanes_hm_bundle_ok "$d" "$path"
}

# _lanes_hm_bundle_ok <decision marker> <lane_dir> — the decision's salvage holds: no commits recorded
# (nothing needed salvaging), or its bundle exists, its cksum is the recorded one and it verifies.
_lanes_hm_bundle_ok() {
  local b
  [ -n "$(_lanes_hm_field "$1" commits)" ] || return 0
  b="$(_lanes_hm_field "$1" bundle)"
  [ -n "$b" ] && [ -f "$b" ] && [ "$(cksum < "$b" 2>/dev/null)" = "$(_lanes_hm_field "$1" cksum)" ] \
    && git -C "$2" bundle verify -q "$b" >/dev/null 2>&1
}

# _lanes_hm_bundled <lanes_root> <lane> <lane_dir> <branch> — lane-remove's unpushed-commit check: 0 only
# when EVERY commit of <branch> not on origin is one the owner's verified `close` salvage bundle holds.
_lanes_hm_bundled() {
  local d="$1/$2.handmerge-decision" c us u
  [ "$(_lanes_hm_field "$d" decision)" = close ] && _lanes_hm_bundle_ok "$d" "$3" || return 1
  c=" $(_lanes_hm_field "$d" commits) "; [ "$c" != "  " ] || return 1
  us="$(git -C "$3" rev-list "$4" --not --remotes=origin 2>/dev/null)" || return 1
  [ -n "$us" ] || return 1
  for u in $us; do case "$c" in *" $u "*) ;; *) return 1 ;; esac; done
  return 0
}

# _lanes_hm_line <lane_dir> <pr> — the AUT-MERGED reason (hold line 1, the `human —` line's text) for
# what _lanes_hm_check found.
_lanes_hm_line() {
  local s="" n=0 c
  if [ "$HM_STATE" = left ]; then
    for c in $HM_LEFT; do n=$((n + 1)); [ "$n" -le 5 ] && s="${s:+$s }${c:0:7}"; done
    [ "$n" -gt 5 ] && s="$s +$((n - 5)) more"
    printf 'AUT-MERGED: %s merged at %s leaves out %s commit(s) of %s (%s) — ask the owner: lane-handmerge-decide %s close|keep' \
      "$2" "${HM_OID:0:12}" "$HM_N" "$HM_REF" "$s" "$1"
  else
    printf 'AUT-MERGED: %s merged at %s, which the lane clone does not hold, so the commits of %s it leaves out cannot be counted — ask the owner: lane-handmerge-decide %s close|keep' \
      "$2" "${HM_OID:0:12}" "$HM_REF" "$1"
  fi
}

# _lanes_hm_hold <lane> <lane_dir> <pr> <was> — write the hold marker and print fleet-closeout's
# `human — <lane> AUT-MERGED: …` line. The lane is not closed: no lane-convert-ready, no check-off, no removal.
_lanes_hm_hold() {
  local h="$(dirname "$2")/$1.handmerge-hold" l
  l="$(_lanes_hm_line "$2" "$3")"
  printf '%s\nwas\t%s\npr\t%s\ndir\t%s\nbranch\t%s\noid\t%s\ntip\t%s\n' "$l" "$4" "$3" "$2" "$HM_REF" "$HM_OID" "$HM_TIP" > "$h.tmp.$$" && mv -f "$h.tmp.$$" "$h"
  _fc "human — $1 $l"
}

# _lanes_hm_gate — fleet-closeout's hand-merged step, run in lanes_fleet_closeout's scope for a lane
# lane-status reads `merged` (reads lane, path, run, lrf, reason; sets hmf). AFTER today's checks (the
# markers, ## Status: done, a live lane process or merge watcher — AC6). Not hand-merged (a READY lane's
# merge) ⇒ 0, hmf empty: today's backstop. A `keep` decision ⇒ `waiting — <lane> kept open by the owner
# (AUT-MERGED)`, 1. No PR / a PR that does not re-read MERGED / an unreadable head ⇒ `waiting — <lane>
# hand-merged: <why>`, 1. Commits left out (or an uncountable head) not covered by a `close` decision ⇒
# the hold (_lanes_hm_hold), 1. Else the hold marker is cleared, ONE `hand-merged — <lane> was <was>; the
# owner merged <pr> outside the run — closing it out[; dismissed findings recorded: <n>]` line is printed
# and hmf=--hand-merged, 0.
_lanes_hm_gate() {
  local root was pr led dz="" n
  root="$(dirname "$path")"; hmf=""
  was="$(_lanes_hm_was "$reason" "$root" "$lane")"
  [ -n "$was" ] || return 0
  if [ "$(_lanes_hm_field "$root/$lane.handmerge-decision" decision)" = keep ]; then _fc "waiting — $lane kept open by the owner (AUT-MERGED)"; return 1; fi
  pr="$(_lanes_hm_pr "$path" "$root" "$lane" "$lrf" "$(_lanes_dash "$(_lanes_runfile_fields "$lrf" | cut -f3)")")"
  [ -n "$pr" ] || { _fc "waiting — $lane hand-merged: no PR recorded or adoptable"; return 1; }
  _lanes_hm_check "$path" "$pr"
  [ "$HM_STATE" != wait ] || { _fc "waiting — $lane hand-merged: $HM_WHY"; return 1; }
  [ "$HM_STATE" = ok ] || _lanes_hm_covered "$root/$lane.handmerge-decision" "$path" || { _lanes_hm_hold "$lane" "$path" "$pr" "$was"; return 1; }
  rm -f "$root/$lane.handmerge-hold"
  led="$path/.supervisor/automate/$run.dismissed-decisions"
  if [ -s "$led" ]; then
    n="$(awk -F'\t' '$1 != "" && $1 != "summary-member" && $1 != "moved" && $2 != "moved" && !($1 in s) { s[$1] = 1; c++ } END { print c + 0 }' "$led" 2>/dev/null)"
    [ "${n:-0}" -gt 0 ] && dz="; dismissed findings recorded: $n"
  fi
  _fc "hand-merged — $lane was $was; the owner merged $pr outside the run — closing it out$dz"
  hmf=--hand-merged
}

# _lanes_hm_shape <status> <pause_reason> — 0 for a run file lane-convert-ready --hand-merged may close
# out: a park `escalated` / `failed` / `drain_died` (as pause_reason, or as status with no pause_reason), or
# a dead lane's `running` run file with no pause_reason.
_lanes_hm_shape() {
  case "${2:-}" in escalated|failed|drain_died) return 0 ;; ''|-|null) ;; *) return 1 ;; esac
  case "${1:-}" in escalated|failed|drain_died|running) return 0 ;; esac
  return 1
}

# _lanes_hm_prepare <runfile> <item> <run-file PR> — lane-convert-ready's hand-merged phase, in its scope
# (LN_*), under the lane's launch lock, BEFORE any write: re-reads the PR as MERGED and re-runs the merged-
# head check itself (fail CLOSED: HM_WHY set, return 1, nothing written), then records an adopted PR in
# `## Current` (current-set --pr) and brings `## Status:` to `paused` (runfile-write), the shape closeout's
# ## Current reconcile and finalize-empty accept. Sets HM_PR, and HM_DROP when the owner's verified `close`
# salvage covers left-out commits of the head branch (the close-out then drops that branch: _lanes_hm_drop).
_lanes_hm_prepare() {
  local rf="$1" item="$2" pr cs tmp out
  HM_PR=""; HM_DROP=""; HM_WHY=""
  pr="$(_lanes_hm_pr "$LN_DIR" "$LN_ROOT" "$LN_LANE" "$rf" "${3:-}")"
  [ -n "$pr" ] || { HM_WHY="hand-merged: no PR recorded or adoptable"; return 1; }
  _lanes_hm_check "$LN_DIR" "$pr"
  case "$HM_STATE" in
    ok) ;;
    wait) HM_WHY="hand-merged: $HM_WHY"; return 1 ;;
    *) _lanes_hm_covered "$LN_ROOT/$LN_LANE.handmerge-decision" "$LN_DIR" || { HM_WHY="hand-merged: $(_lanes_hm_line "$LN_DIR" "$pr")"; return 1; }
       HM_DROP="$HM_REF" ;;
  esac
  case "${3:-}" in ''|-|null)
    cs="$(awk '/^## / { sec = $0; next } sec == "## Current" && /^- item:/ { n = split($0, a, / \| /)
      for (i = 2; i <= n; i++) if (index(a[i], "status: ") == 1) { print substr(a[i], 9); exit } }' "$rf" 2>/dev/null)"
    out="$(bash "$HELPERS" current-set "$rf" --item "$item" --status "${cs:-running}" --pr "$pr" 2>&1)" \
      || { HM_WHY="hand-merged: current-set --pr failed: $(printf '%s' "$out" | tr '\n' ' ')"; return 1; } ;;
  esac
  if ! grep -qE '^## Status:[[:space:]]*paused[[:space:]]*$' "$rf"; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/lane-hm.XXXXXX" 2>/dev/null)" || { HM_WHY="hand-merged: could not stage the run file"; return 1; }
    if ! sed 's/^## Status:.*$/## Status: paused/' "$rf" > "$tmp" || ! out="$(bash "$HELPERS" runfile-write "$rf" < "$tmp" 2>&1)"; then
      rm -f "$tmp"; HM_WHY="hand-merged: runfile-write failed: $(printf '%s' "$out" | tr '\n' ' ')"; return 1
    fi
    rm -f "$tmp"
  fi
  HM_PR="$pr"
}

# _lanes_hm_drop <closeout output> — closeout kept HM_DROP (`local tip … != merged head … (<branch> kept)`),
# which closeout-settle's branch probe would record as an unsafe leftover — a `.closeout-leftover` marker
# both fleet-closeout and lane-remove refuse on. When the owner's `close` salvage still verifies and still
# names this tip, the branch is deleted (its left-out commits live in the verified bundle) and 0 is returned
# so the caller re-runs closeout (idempotent: it then reads the branch `already deleted`). Else 1.
_lanes_hm_drop() {
  local d="$LN_ROOT/$LN_LANE.handmerge-decision" b
  case "$1" in *"closeout: skipped — local tip "*"($HM_DROP kept)"*) ;; *) return 1 ;; esac
  [ "$(git -C "$LN_DIR" rev-parse -q --verify "refs/heads/$HM_DROP" 2>/dev/null)" = "$(_lanes_hm_field "$d" tip)" ] || return 1
  _lanes_hm_bundle_ok "$d" "$LN_DIR" || return 1
  git -C "$LN_DIR" branch -D "$HM_DROP" >/dev/null 2>&1 || return 1
  b="$(_lanes_hm_field "$d" bundle)"
  if [ -n "$b" ]; then echo "lane-convert-ready: dropped $HM_DROP — its left-out commits are in the owner's verified salvage <primary>-lanes/$LN_PARENT/salvage/${b##*/}"
  else echo "lane-convert-ready: dropped $HM_DROP — the owner closed it out (AUT-MERGED) and none of its commits was off origin"; fi
}

# lane-handmerge-decide <lane_dir> close|keep — the owner's AUT-MERGED answer for a lane HELD because its
# hand-merged PR leaves lane commits out (or its merged head is not in the lane clone). Refused (exit 1,
# nothing written) with no hold or `keep` to answer, or a live lane process. `keep` ⇒ the decision marker
# reads keep; fleet-closeout then waits (`kept open by the owner (AUT-MERGED)`) until a later `close`.
# `close` ⇒ re-reads the PR and the merged-head check, then FIRST writes a `git bundle` of the left-out
# commits (`refs/heads/<branch> ^<merged head>`; when the head is not in the clone, the branch's commits not
# on origin) to `<primary>-lanes/<parent>/salvage/<lane>-handmerge-<UTC stamp>-<pid>.bundle` and verifies it
# (`git bundle verify`, run in the lane clone — failure refuses and removes it; nothing is pushed), then
# records the decision (branch, merged head, tip, commits, bundle, cksum) and clears the hold: the next
# fleet-closeout closes the lane out. Each decision appends one parent `## Progress` line. Exit 0 / 1.
lanes_handmerge_decide() {
  local dir="${1:-}" dec="${2:-}"
  [ "$#" -eq 2 ] || die "usage: lane-handmerge-decide <lane_dir> close|keep"
  case "$dec" in close|keep) ;; *) die "lane-handmerge-decide: the decision is close or keep, not '$dec'" ;; esac
  _lane_ctx "$dir" || die "lane-handmerge-decide: not a lane: ${dir:-<none>}"
  local L="$LN_LANE" h d src pr was pid st f="" c="" ck="" rel=""
  h="$LN_ROOT/$L.handmerge-hold"; d="$LN_ROOT/$L.handmerge-decision"
  _hd_refuse() { echo "lane-handmerge-decide: refused — $L — $1"; return 1; }
  if [ -f "$h" ]; then src="$h"
  elif [ "$(_lanes_hm_field "$d" decision)" = keep ]; then src="$d"
  else _hd_refuse "no AUT-MERGED hold to answer (fleet-closeout writes it when a hand-merged PR leaves lane commits out)"; return 1; fi
  pr="$(_lanes_hm_field "$src" pr)"; was="$(_lanes_hm_field "$src" was)"
  [ -n "$pr" ] || { _hd_refuse "the hold names no PR"; return 1; }
  pid="$(_lt_get "$LN_TABLE" "$L" 5)"; st="$(_lt_get "$LN_TABLE" "$L" 6)"
  if lanes_proc_alive "$pid" "$st" "$LN_DIR"; then _hd_refuse "live lane process (pid $pid)"; return 1; fi
  _lanes_hm_check "$LN_DIR" "$pr"
  [ "$HM_STATE" != wait ] || { _hd_refuse "$HM_WHY — re-run once it reads"; return 1; }
  if [ "$dec" = close ] && [ -n "$HM_TIP" ]; then
    case "$HM_STATE" in
      left) c="$HM_LEFT" ;;
      unreadable) c="$(git -C "$LN_DIR" rev-list "refs/heads/$HM_REF" --not --remotes=origin 2>/dev/null)" \
                    || { _hd_refuse "the commits of $HM_REF not on origin cannot be listed"; return 1; }
                  c="$(printf '%s\n' "$c" | sed '/^$/d' | tr '\n' ' ' | sed 's/ $//')" ;;
    esac
    if [ -n "$c" ]; then
      mkdir -p "$LN_ROOT/salvage" || { _hd_refuse "could not create $LN_ROOT/salvage"; return 1; }
      f="$LN_ROOT/salvage/$L-handmerge-$(date -u +%Y%m%dT%H%M%SZ)-$$.bundle"
      if [ "$HM_STATE" = left ]; then git -C "$LN_DIR" bundle create -q "$f" "refs/heads/$HM_REF" "^$HM_OID" >/dev/null 2>&1
      else git -C "$LN_DIR" bundle create -q "$f" "refs/heads/$HM_REF" --not --remotes=origin >/dev/null 2>&1; fi
      if [ ! -s "$f" ] || ! git -C "$LN_DIR" bundle verify -q "$f" >/dev/null 2>&1; then
        rm -f "$f"; _hd_refuse "the salvage bundle of $HM_REF could not be written and verified — nothing recorded"; return 1
      fi
      ck="$(cksum < "$f")"; rel="<primary>-lanes/$LN_PARENT/salvage/${f##*/}"
    fi
  fi
  printf 'AUT-MERGED %s\ndecision\t%s\nwas\t%s\npr\t%s\ndir\t%s\nbranch\t%s\noid\t%s\ntip\t%s\ncommits\t%s\nbundle\t%s\ncksum\t%s\n' \
    "$dec" "$dec" "$was" "$pr" "$LN_DIR" "$HM_REF" "$HM_OID" "$HM_TIP" "$c" "$f" "$ck" > "$d.tmp.$$" && mv -f "$d.tmp.$$" "$d" \
    || { rm -f "$d.tmp.$$"; _hd_refuse "could not record the decision"; return 1; }
  [ "$dec" = keep ] || rm -f "$h"
  bash "$HELPERS" progress-append "$LN_PRIMARY/.supervisor/automate/$LN_PARENT.md" \
    "lane hand-merged: $L ($LN_RUN) — owner AUT-MERGED $dec for $pr${rel:+; salvage kept at $rel}" >/dev/null 2>&1 || true
  if [ "$dec" = keep ]; then echo "lane-handmerge-decide: $L keep — the lane stays open; fleet-closeout waits on it (AUT-MERGED)"
  elif [ -n "$f" ]; then echo "lane-handmerge-decide: $L close — salvaged $(printf '%s\n' $c | grep -c .) commit(s) of $HM_REF to $f (verified); the next fleet-closeout closes the lane out"
  else echo "lane-handmerge-decide: $L close — nothing left to salvage; the next fleet-closeout closes the lane out"; fi
}

# _lanes_escalation_json <runfile> <state> — `{"escalation": …, "network_retry": …}` (automate-followups/41).
# escalation: the run file's ## Current `- escalation_cause:` line as {cause, check, sha, error} (absent fields null),
# or null. network_retry: for a `network` park, or a lane running again with a `network retry` line as its last
# dated Progress line — {used, max, state}: used = the `network retry <k>: <pr>` lines naming the lane's PR, max =
# LOOMWRIGHT_NETWORK_RETRY_MAX (default 3, automate-auto-resume.sh network_back's bound), state `retrying` (the lane
# is running that re-drain), `waiting` (parked network, retries left: the merge watcher hands it back once GitHub
# answers) or `exhausted` (no automatic retry left: the owner decides). null otherwise.
_lanes_escalation_json() {
  local rf="$1" st="$2" line pr used max ns
  [ -f "$rf" ] || { printf '{"escalation":null,"network_retry":null}'; return 0; }
  line="$(awk '/^## Current/ && !s { s = 1; c = 1; next } /^## / { c = 0 } c && /^- escalation_cause: / { print; exit }' "$rf" 2>/dev/null)"
  pr="$(awk '/^## Current/ && !s { s = 1; c = 1; next } /^## / { c = 0 } c && /^- item: / { n = split($0, a, / \| /)
    for (i = 1; i <= n; i++) if (index(a[i], "pr: ") == 1) { print substr(a[i], 5); exit } }' "$rf" 2>/dev/null)"
  max="${LOOMWRIGHT_NETWORK_RETRY_MAX:-3}"; case "$max" in ''|*[!0-9]*) max=3 ;; esac
  used=0; ns=""
  case "$pr" in http://*|https://*)
    # the line's shape and its readers live in net-transient.sh (one copy); a missing library reads no retry state
    declare -F net_retry_count >/dev/null 2>&1 || . "${HERE:-.}/net-transient.sh" 2>/dev/null || pr=-
    [ "$pr" = - ] || used="$(net_retry_count "$rf" "$pr")"
    [ "$pr" = - ] || case "$line" in
      "- escalation_cause: network "*|"- escalation_cause: network") if [ "${used:-0}" -ge "$max" ]; then ns=exhausted; else ns=waiting; fi ;;
      *) [ "$st" = running ] && net_retry_newest "$rf" "$pr" && ns=retrying ;;
    esac ;;
  esac
  jq -n -c --arg l "$line" --arg ns "$ns" --argjson u "${used:-0}" --argjson m "$max" '
    def f($k): ($l | sub("^- "; "") | split(" | ") | map(select(startswith($k + ": ")) | .[($k | length) + 2:]) | first // null)
      | if . == "null" or . == "" then null else . end;
    {escalation: (if $l == "" then null else {cause: f("escalation_cause"), check: f("check"), sha: f("sha"), error: f("error")} end),
     network_retry: (if $ns == "" then null else {used: $u, max: $m, state: $ns} end)}' 2>/dev/null \
    || printf '{"escalation":null,"network_retry":null}'
}
