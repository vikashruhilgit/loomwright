#!/usr/bin/env bash
# merged-head.sh — the ONE answer to "does this merged PR's head contain that local tip?", which decides whether a
# close-out may drop a local branch or worktree with nothing lost. SOURCED, never run.
# Callers: closeout-settle's branch and worktree probes (automate-trail.d/closeout-settle.sh) and the hand-merged
# lane check (automate-lanes.d/handmerge.sh _lanes_hm_check). Neither keeps its own copy (test-merged-head.sh).
#
#   merged_head_judge <dir> <tip> <merged headRefOid> <pr_url> [<gh>]
#     <dir> the clone (or a worktree of it) that holds <tip>; <gh> the gh binary (default gh). Always returns 0; sets
#     MH_STATE  contained  the tip is the merged head or an ancestor of it: nothing of it is left out
#               left       the tip holds commits the merged head lacks
#               unknown    neither read below answered — a caller keeps the branch and asks (fail CLOSED)
#     MH_BY     git | compare — which read answered ("" for unknown)
#
# The clone often lacks the merged head: the owner's "Update branch" click makes a merge commit on GitHub, and a squash
# merge never brings it to the base branch. So, in order:
#   1. git, when the clone holds the merged head — else after `git fetch origin refs/pull/<n>/head`, the PR's own ref:
#      it moves no branch or remote-tracking ref and still answers once the head branch is deleted. The fetched ref is
#      never trusted by name: only the exact merged head being in the clone afterwards counts, so another repository's
#      PR <n>, or a failed fetch, proves nothing.
#   2. GitHub's compare of <merged head>...<tip>. `contained` needs both shas echoed back, the tip as the merge base
#      and nothing ahead; a tip GitHub never saw (an unpushed commit) is a 404 ⇒ unknown.
# bash 3.2 / BSD-userland safe.
# shellcheck disable=SC2034 # MH_BY: read by the sourcing script
MH_STATE=unknown; MH_BY=""
_mh_sha_ok() { case "$1" in ''|*[!0-9a-f]*) return 1 ;; esac; [ "${#1}" -eq 40 ] || [ "${#1}" -eq 64 ]; }
_mh_has() { git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null; }

merged_head_judge() {
  local dir="$1" tip="$2" oid="$3" pr="$4" gh="${5:-gh}" n="" slug="" rc cmp
  MH_STATE=unknown; MH_BY=""
  _mh_sha_ok "$tip" && _mh_sha_ok "$oid" || return 0
  case "$pr" in https://*/*/*/pull/*) n="${pr##*/pull/}"; slug="${pr%/pull/*}"; slug="${slug#https://*/}" ;; esac
  case "$n" in *[!0-9]*) n="" ;; esac
  if [ -n "$n" ] && ! _mh_has "$dir" "$oid"; then
    GIT_TERMINAL_PROMPT=0 git -C "$dir" fetch -q --no-tags origin "refs/pull/$n/head" >/dev/null 2>&1 </dev/null
  fi
  if _mh_has "$dir" "$oid"; then
    git -C "$dir" merge-base --is-ancestor "$tip" "$oid" >/dev/null 2>&1; rc=$?
    case "$rc" in
      0) MH_STATE=contained; MH_BY=git; return 0 ;;
      1) MH_STATE=left; MH_BY=git; return 0 ;;
    esac
  fi
  [ -n "$n" ] || return 0
  cmp="$("$gh" api "repos/$slug/compare/$oid...$tip" 2>/dev/null </dev/null)" || return 0
  cmp="$(printf '%s' "$cmp" | "${LOOMWRIGHT_JQ_BIN:-jq}" -r --arg o "$oid" --arg t "$tip" '
    if type != "object" or .base_commit.sha != $o or (.ahead_by | type) != "number" then "unknown"
    elif .ahead_by > 0 then "left"
    elif .ahead_by == 0 and .merge_base_commit.sha == $t then "contained"
    else "unknown" end' 2>/dev/null)"
  case "$cmp" in contained|left) MH_STATE="$cmp"; MH_BY=compare ;; esac
  return 0
}
