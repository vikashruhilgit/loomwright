# --------------------------------------------------------------------------- #
# closeout-settle
# --------------------------------------------------------------------------- #
# closeout-settle <runfile> <item> --pr <pr_url> [--cleanup auto|ask] [--only-step <step>[,<step>…]] [--session-id <sid>] [--record-marker]
# The ONE close-out leftover handler (SKILL §6 step 1 "Close-out leftover gate"). Every caller of
# `closeout` pipes that ONE invocation's output here (stdin) and acts only on what this prints; no
# caller classifies or cleans a leftover itself. Steps:
#   1. complete-vs-leftover: `automate-helpers.sh closeout-classify --run <run_id> --item <item>
#      --pr <pr_url> --record <runfile>` (CLOSEOUT_TABLE, unchanged) — so `--record`'s
#      `nothing to close out` line is written exactly as the sequential callers always asked for it.
#      A classify that exits non-zero or prints nothing is ONE leftover row (step `classify`).
#   2. each leftover row gets exactly ONE class from SETTLE_TABLE below, re-probed against LIVE git
#      state (never inferred from the row's detail text): `safe` or `unsafe — <why>`.
#   3. `--cleanup auto` cleans every safe leftover, with no question, under the run lock
#      (`automate-closeout:<run_id>`, re-entering a caller's lock via --session-id, released with
#      --owner only — the same _run_lock_in path closeout takes). `--cleanup ask` — the default, and
#      what any other value falls back to — cleans nothing. Nothing is cleaned while a live process
#      holds the run lock: a `run_lock_held` row from classify, or a refused acquire, turns cleaning off.
#      `--only-step <step>[,…]` narrows `--cleanup auto` to the rows whose step (column 5) is listed —
#      the rows an owner chose to clean; every other row is classified as usual but never cleaned (a
#      safe one reads `safe`, not cleaned) and is printed as a leftover. An empty list cleans nothing.
# OUTPUT (stdout; every line is one of these, in this order):
#  - closeout-settle: cleaned <kind> <name> — <why safe>     one per cleaned leftover, with ONE matching
#                                                           ## Progress line (`<ts> closeout:` + the same
#                                                           ` cleaned <kind> <name> — <why safe>` text,
#                                                           through `automate-helpers.sh progress-append`)
#  - leftover<TAB><run><TAB><item><TAB><pr><TAB><step><TAB><detail><TAB><class><TAB><command>
#                                                           one per leftover left over. Columns 1–6 are
#                                                           closeout-classify's row byte for byte; <class>
#                                                           is `safe` (cleanable, not cleaned: --cleanup
#                                                           ask, or the lock was held) or `unsafe — <why>`;
#                                                           <command> is the command that cleans a safe
#                                                           row, or the salvage command of an unsafe one —
#                                                           printed, never run here. So a question reads
#                                                           `[<class>] would run: <command>` (safe) or
#                                                           `[<class>] to salvage: <command>` (unsafe).
#  - run_lock_held<TAB>…                                     classify's row, passed through unchanged
#  - closeout-settle: not cleaned — run lock held (<detail>) --cleanup auto met a held lock
#  - closeout-settle: progress not written — <runfile>       a cleaned line that progress-append refused
#  - closeout-settle: marker written|removed — <path>        --record-marker (below)
#  - closeout-settle: marker not written — <reason>
#  - complete                                                LAST, and only when no leftover and no
#                                                           run_lock_held row is left (all cleaned, or
#                                                           classify said complete)
# Callers read: the LAST line `complete` ⇒ nothing left; else the `leftover<TAB>` rows (column 7 says
# safe/unsafe, column 8 the command) and the `run_lock_held<TAB>` rows, as they read classify's.
# kinds: `worktree` (name = the worktree path), `branch` (the PR's head branch), `sync` (the base
# branch); a non-git step's leftover has kind = its step and name = <item>.
# --record-marker (the contract Subtasks 2 and 3 read; callers that cannot ask pass it unconditionally —
# the `## Current` gate lives HERE, never in a caller): the marker is `<runfile dir>/<run_id>.closeout-leftover`.
#   * leftovers left over, no run_lock_held row, and `## Current`'s item line names <item> (a leading
#     `./` stripped on both sides) at `status: done` (closeout reconciled it) ⇒ the marker is (re)written
#     atomically: line 1 a ≤ 200-char human summary of the FIRST leftover,
#     `<kind> <name> — <why unsafe | "safe, not cleaned under ask">; to salvage: <command>`, then every
#     8-column row left over. Any other `## Current` ⇒ nothing written, and
#     `closeout-settle: marker not written — ## Current not done (the next closeout retries)`: a merged
#     item that is not done is closed out again by the next RECONCILE / lane-convert-ready re-run.
#   * the settle ends `complete` ⇒ an existing marker is removed.
#   * run_lock_held rows ⇒ the marker is left as it is (nothing ran).
# Whether a tip is contained in the merged head is merged-head.sh's one answer (it fetches a merged head this
# clone lacks, then asks GitHub's compare). A marker an older version wrote because the head was not in the
# clone therefore clears itself on the next --cleanup auto settle.
# Fail CLOSED: no --pr, `gh pr view` failing, a containment nobody could read, an unresolved base, a
# missing run file or any probe that cannot read its state ⇒ that row is `unsafe`. Missing arguments ⇒
# ONE `guard` row. Never asks, never notifies, always exits 0.
# Never pushes, merges, resets, stashes or deletes a remote branch; every such command below is a
# printed salvage string. The only mutations are SETTLE_TABLE's three cleanups, each only for a safe
# row under --cleanup auto: `git branch -D` of the PR's head branch, a worktree removal through
# closeout's own salvage gate (_co_wt_remove, closeout.sh — never a second copy, never --force), and
# `git branch -f <base> origin/<base>` (a pure fast-forward of a base checked out nowhere); plus the
# `## Progress` lines, the marker, `git fetch -q origin <base>` for the sync probe and merged-head.sh's
# fetch of the PR's own ref (objects only).
# Honest limit: the worktree salvage verdict (`ignored: ok`) is known only when the removal runs, so
# under `ask` a worktree reads `safe` on its ancestry and clean tree alone; under `auto` a failed
# salvage turns that row `unsafe` and keeps the worktree.

# SETTLE_TABLE — the ONE leftover → class table: `<step>|<detail pattern>|<rule>|<why>|<command>`, the
# detail pattern a bash case pattern over closeout-classify's column 6 (the text after "closeout: "),
# first match wins. <rule> `probe_worktree` / `probe_branch` / `probe_sync` re-reads live git state
# and decides safe or unsafe itself (the probes below; <why>/<command> empty); `unsafe` is unsafe with
# that why and command ({pr} {item} {rf} {root} {base} filled in). Safe only when the probe proves:
#  - probe_branch    the PR's local head branch, its tip an ancestor of the merged headRefOid, checked
#                   out in NO worktree at probe time ⇒ `git branch -D <branch>`. A branch any worktree
#                   holds is unsafe (git refuses the delete) — under auto and ask alike; closeout prints
#                   the worktree row before the branch row, so under auto a safe worktree is removed
#                   first and the branch, probed after it against live state, then reads no holder
#  - probe_worktree  each linked worktree on the head branch: HEAD an ancestor of the merged head, clean
#                   (`git status --porcelain` empty) ⇒ removed through _co_wt_remove (salvage first)
#  - probe_sync      the primary on another branch, clean (tracked files), the base checked out in NO
#                   worktree, and after `git fetch -q origin <base>` the local base an ancestor of
#                   origin/<base> ⇒ `git branch -f <base> origin/<base>`
# Everything else — every stamp / checkoff / current / guard / gate / lock / unknown / none / classify
# row and every refusal not listed — is unsafe.
SETTLE_TABLE='worktree|skipped — kept worktree *|probe_worktree||
worktree|removed — worktree *; kept *|probe_worktree||
worktree|*|unsafe|the worktree step did not run (head branch or base branch unresolved)|gh pr view {pr} --json headRefName,headRefOid
sync|skipped — primary checkout is on * (neither * nor the PR head)|probe_sync||
sync|skipped — primary checkout is on a detached HEAD|unsafe|the primary checkout is on a detached HEAD|git -C {root} status
sync|skipped — uncommitted changes outside the trail paths *|unsafe|the primary checkout has uncommitted changes|git -C {root} status
sync|skipped — git pull --ff-only refused *|unsafe|local {base} does not fast-forward to origin/{base}|git -C {root} log --oneline origin/{base}..{base}
sync|*|unsafe|the base-branch sync did not run|git -C {root} status
branch|skipped — local tip * != merged head *|probe_branch||
branch|skipped — branch checked out in primary *|probe_branch||
branch|skipped — git branch -D * refused *|probe_branch||
branch|*|unsafe|the head branch is unresolved|gh pr view {pr} --json headRefName,headRefOid
stamp|*|unsafe|the requirement is not stamped done|bash automate-helpers.sh closeout {rf} {item} {pr}
checkoff|*|unsafe|the Queue item is not checked off|grep -nF -- {item} {rf}
current|*|unsafe|## Current is not reconciled|bash automate-helpers.sh closeout {rf} {item} {pr}
lock|*|unsafe|a dead or unreadable holder keeps the run lock|bash run-lock.sh status --root {root}
gate|*|unsafe|the PR does not read as merged|gh pr view {pr} --json state,mergedAt
guard|*|unsafe|a close-out guard stopped it|bash automate-helpers.sh closeout {rf} {item} {pr}
*|*|unsafe|an unclassified close-out leftover|bash automate-helpers.sh closeout {rf} {item} {pr}'

# Per-settle state (one settle per process).
CS_RF=""; CS_ROOT=""; CS_ITEM=""; CS_PR=""; CS_RUN="-"; CS_STATE_ERR=""
CS_PR_DONE=0; CS_PR_ERR=""; CS_HEAD_REF=""; CS_HEAD_OID=""
CS_BASE_DONE=0; CS_BASE=""; CS_BASE_ERR=""
CS_CLEAN=0                                  # the run lock is closeout's CO_ROOT/CO_OWNER/CO_LOCKED
CS_RULE=""; CS_WHY=""; CS_CMD=""            # _cs_rule's answer
CS_C=""; CS_W=""; CS_X=""                   # one probe's answer: class, why, command
CS_KIND=""; CS_NAME=""                      # the row's kind/name (cleaned lines, marker line 1)
CS_RESOLVED=0                               # the probe cleaned everything the row named

_cs_tidy() { printf '%s' "$1" | tr '\t\n' '  '; }
_cs_fill() {
  local s="$1"
  s="${s//\{pr\}/${CS_PR:--}}"; s="${s//\{item\}/$CS_ITEM}"; s="${s//\{rf\}/${CS_RF:-<runfile>}}"
  s="${s//\{root\}/${CS_ROOT:-.}}"; s="${s//\{base\}/${CS_BASE:-<base>}}"
  printf '%s' "$s"
}
# _cs_rule <step> <detail> — the first SETTLE_TABLE row whose step and pattern match ⇒ CS_RULE/WHY/CMD.
_cs_rule() {
  local ts tp tr tw tc
  while IFS='|' read -r ts tp tr tw tc; do
    [ -n "$ts" ] || continue
    # shellcheck disable=SC2254 # the patterns are the point
    case "$1" in $ts) ;; *) continue ;; esac
    # shellcheck disable=SC2254
    case "$2" in $tp) CS_RULE="$tr"; CS_WHY="$tw"; CS_CMD="$tc"; return 0 ;; esac
  done <<EOF
$SETTLE_TABLE
EOF
  CS_RULE=unsafe; CS_WHY="no SETTLE_TABLE row"; CS_CMD="-"
}
# merged-head.sh (sourced) — a missing library answers unknown, so nothing is dropped.
# shellcheck source=../merged-head.sh disable=SC1091
. "$HERE/merged-head.sh" 2>/dev/null || merged_head_judge() { MH_STATE=unknown; MH_BY=""; }
# _cs_contained <dir> <tip> — 0 when the merged head contains <tip>; else 1 with CS_LEFT the why and CS_LEFT_X
# the command ("" when the tip holds commits of its own: the caller names its own salvage).
CS_LEFT=""; CS_LEFT_X=""
_cs_contained() {
  local o="$CS_HEAD_OID" get="git fetch origin refs/pull/${CS_PR##*/pull/}/head"
  # no `-C <path>`: the watcher writes this command into the run file, whose push refuses a home path
  CS_LEFT=""; CS_LEFT_X=""
  merged_head_judge "$1" "$2" "$o" "$CS_PR" "$GH"
  case "$MH_STATE" in
    contained) return 0 ;;
    left) if [ "$MH_BY" = compare ]; then   # GitHub knows the tip, and this clone lacks the merged head: get it first
        CS_LEFT="${2:0:12} holds commits the merged head ${o:0:12} lacks (GitHub's compare)"
        CS_LEFT_X="$get && git log --oneline ${o:0:12}..${2:0:12}"; return 1
      fi
      CS_LEFT="${2:0:12} is not reachable from the merged head ${o:0:12} (unpushed commits)" ;;
    *) CS_LEFT="${2:0:12} could not be compared with the merged head ${o:0:12} (neither git nor GitHub's compare gave an answer)"
       CS_LEFT_X="$get" ;;
  esac
  return 1
}
_cs_anc() { git merge-base --is-ancestor "$1" "$2" >/dev/null 2>&1; }
_cs_unsafe() { CS_C=unsafe; CS_W="$1"; CS_X="$2"; }
# The PR's head branch + merged head, read once (fail CLOSED into CS_PR_ERR).
_cs_pr_load() {
  [ "$CS_PR_DONE" = 1 ] && return 0
  CS_PR_DONE=1
  if [ -z "$CS_PR" ]; then CS_PR_ERR="no --pr given, so the merged head is unknown"; return 0; fi
  if ! _co_pr_head "$CS_PR"; then
    CS_PR_ERR="gh pr view failed, so the merged head is unknown"; return 0
  fi
  CS_HEAD_REF="$CO_HEAD_REF"; CS_HEAD_OID="$CO_HEAD_OID"
  if [ -z "$CS_HEAD_REF" ] || [ -z "$CS_HEAD_OID" ]; then
    CS_PR_ERR="gh pr view gave no headRefName/headRefOid"; CS_HEAD_REF=""; CS_HEAD_OID=""
  fi
}
_cs_base_load() {
  [ "$CS_BASE_DONE" = 1 ] && return 0
  CS_BASE_DONE=1
  local b
  if b="$(bash "$HERE/resolve-base-branch.sh" --repo "$CS_ROOT" 2>/dev/null </dev/null)" && [ -n "$b" ]; then
    CS_BASE="$b"
  else
    CS_BASE=""; CS_BASE_ERR="the base branch is unresolved (${b%%$'\n'*})"
  fi
}
# The worktree lookups are closeout's _co_wts_on (closeout.sh): `_co_wts_on <b> "$CS_ROOT"` is every
# linked worktree on <b> but this checkout (closeout step 3a's set, byte for byte); with `all` it is
# every holder of <b>, the primary included.
# _cs_wt_class <wt> — one worktree: CS_C/W/X (safe ⇒ the salvage-then-remove command) and CS_WT_HEAD, the HEAD judged.
CS_WT_HEAD=""
_cs_wt_class() {
  local wt="$1" h dirty o="$CS_HEAD_OID"
  h="$(git -C "$wt" rev-parse -q --verify HEAD 2>/dev/null)"
  CS_WT_HEAD="$h"
  if [ -z "$h" ]; then _cs_unsafe "worktree $wt: HEAD unreadable" "git -C $wt status"; return 0; fi
  if ! _cs_contained "$wt" "$h"; then
    _cs_unsafe "worktree $wt: HEAD $CS_LEFT" "${CS_LEFT_X:-git -C $wt log --oneline ${o:0:12}..HEAD && git -C $wt push origin HEAD:refs/heads/$CS_HEAD_REF}"; return 0
  fi
  if ! dirty="$(git -C "$wt" status --porcelain 2>/dev/null)"; then
    _cs_unsafe "worktree $wt: git status failed" "git -C $wt status"; return 0
  fi
  if [ -n "$dirty" ]; then _cs_unsafe "worktree $wt: dirty tree (uncommitted changes)" "git -C $wt status"; return 0; fi
  CS_C=safe; CS_W="HEAD ${h:0:12} is an ancestor of merged head ${o:0:12}, clean"
  CS_X="worktree-salvage.sh $wt --reason \"automate closeout\" --ignored --allow-unsalvaged && git worktree remove $wt"
}
# _cs_pr_ready — the PR/base preconditions every branch/worktree probe shares (0 = probe can run).
_cs_pr_ready() {
  _cs_pr_load; _cs_base_load
  if [ -n "$CS_PR_ERR" ]; then _cs_unsafe "$CS_PR_ERR" "gh pr view ${CS_PR:-<pr_url>} --json headRefName,headRefOid"; return 1; fi
  if [ -n "$CS_BASE_ERR" ]; then _cs_unsafe "$CS_BASE_ERR" "bash resolve-base-branch.sh --repo $CS_ROOT"; return 1; fi
  if [ "$CS_HEAD_REF" = "$CS_BASE" ]; then _cs_unsafe "the head branch is the base branch ($CS_BASE)" "git -C $CS_ROOT status"; return 1; fi
  return 0
}
# _cs_cleaned <kind> <name> <why> — the cleaned line, and its ONE ## Progress line.
_cs_cleaned() {
  local ts; ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "closeout-settle: cleaned $1 $2 — $3"
  bash "$HERE/automate-helpers.sh" progress-append "$CS_RF" "$ts closeout: cleaned $1 $2 — $3" >/dev/null 2>&1 || echo "closeout-settle: progress not written — $CS_RF"
}

_cs_probe_worktree() {
  CS_KIND=worktree; CS_RESOLVED=0
  _cs_pr_ready; local rc=$?
  CS_NAME="${CS_HEAD_REF:--}"; [ "$rc" -eq 0 ] || return 0
  local wts wt ucls="" uw="" ux="" un="" sn="" sx="" sw=""
  wts="$(_co_wts_on "$CS_HEAD_REF" "$CS_ROOT")"
  if [ -z "$wts" ]; then
    CS_NAME="$CS_HEAD_REF"
    _cs_unsafe "no worktree on $CS_HEAD_REF any more (the state changed since the close-out)" "git -C $CS_ROOT worktree list"; return 0
  fi
  while IFS= read -r wt; do
    [ -n "$wt" ] || continue
    _cs_wt_class "$wt"
    if [ "$CS_C" = safe ] && [ "$CS_CLEAN" = 1 ]; then
      if _co_wt_remove "$wt" "$CS_WT_HEAD"; then _cs_cleaned worktree "$wt" "$CS_W, salvage ok"; continue; fi
      _cs_unsafe "worktree $wt: the salvage gate kept it $CO_WT_WHY" "git -C $wt status --ignored"
    fi
    if [ "$CS_C" = safe ]; then
      [ -n "$sn" ] || { sn="$wt"; sw="$CS_W"; }
      sx="${sx:+$sx && }$CS_X"
    elif [ -z "$ucls" ]; then ucls=unsafe; uw="$CS_W"; ux="$CS_X"; un="$wt"
    fi
  done <<EOF
$wts
EOF
  if [ -n "$ucls" ]; then CS_NAME="$un"; _cs_unsafe "$uw" "$ux"
  elif [ -n "$sn" ]; then CS_NAME="$sn"; CS_C=safe; CS_W="$sw"; CS_X="$sx"
  else CS_RESOLVED=1
  fi
}

_cs_probe_branch() {
  CS_KIND=branch; CS_RESOLVED=0
  _cs_pr_ready; local rc=$?
  CS_NAME="${CS_HEAD_REF:--}"; [ "$rc" -eq 0 ] || return 0
  local b="$CS_HEAD_REF" o="$CS_HEAD_OID" tip h
  CS_NAME="$b"
  if ! tip="$(git rev-parse -q --verify "refs/heads/$b" 2>/dev/null)"; then
    _cs_unsafe "no local $b any more (the state changed since the close-out)" "git -C $CS_ROOT branch --list $b"; return 0
  fi
  # AC2(a): safe only when NO worktree has the branch checked out NOW (git refuses the delete otherwise) —
  # the same answer under auto and ask for the same live state. The first holder names the why and command.
  h="$(_co_wts_on "$b" "$CS_ROOT" all | head -n1)"
  if [ -n "$h" ]; then
    if [ "$(cd "$h" 2>/dev/null && pwd -P)" = "$CS_ROOT" ]; then
      _cs_unsafe "$b is checked out in the primary checkout" "git -C $CS_ROOT status"; return 0
    fi
    _cs_wt_class "$h"
    if [ "$CS_C" = safe ]; then
      _cs_unsafe "$b is checked out in the worktree $h (that worktree is safe to remove; git branch -D refuses while it holds $b)" "$CS_X && git branch -D $b"
    else
      _cs_unsafe "$b is checked out in a worktree that is not safe to remove — $CS_W" "$CS_X"
    fi
    return 0
  fi
  if ! _cs_contained "$CS_ROOT" "$tip"; then
    _cs_unsafe "tip $CS_LEFT" "${CS_LEFT_X:-git log --oneline ${o:0:12}..$b && git push origin $b}"; return 0
  fi
  CS_C=safe; CS_X="git branch -D $b"
  CS_W="tip ${tip:0:12} is an ancestor of merged head ${o:0:12}, checked out nowhere"
  [ "$CS_CLEAN" = 1 ] || return 0
  # the proof is for $tip: a branch that moved while GitHub was read is judged again, never dropped
  if [ "$(git rev-parse -q --verify "refs/heads/$b" 2>/dev/null)" != "$tip" ]; then
    _cs_unsafe "$b moved while it was being checked (it was at ${tip:0:12})" "git log --oneline ${tip:0:12}..$b"; return 0
  fi
  if git branch -D "$b" >/dev/null 2>&1; then _cs_cleaned branch "$b" "$CS_W"; CS_RESOLVED=1; return 0; fi
  _cs_unsafe "git branch -D $b refused" "git -C $CS_ROOT worktree list"
}

_cs_probe_sync() {
  CS_KIND=sync; CS_RESOLVED=0
  _cs_base_load
  local base="$CS_BASE" cur dirty h
  CS_NAME="${base:--}"
  if [ -n "$CS_BASE_ERR" ]; then _cs_unsafe "$CS_BASE_ERR" "bash resolve-base-branch.sh --repo $CS_ROOT"; return 0; fi
  cur="$(git symbolic-ref -q --short HEAD 2>/dev/null)"
  if [ -z "$cur" ] || [ "$cur" = "$base" ]; then
    _cs_unsafe "the primary checkout is on ${cur:-a detached HEAD} (the state changed since the close-out)" "git -C $CS_ROOT status"; return 0
  fi
  if ! dirty="$(git status --porcelain --untracked-files=no 2>/dev/null)"; then
    _cs_unsafe "git status failed in the primary checkout" "git -C $CS_ROOT status"; return 0
  fi
  if [ -n "$dirty" ]; then _cs_unsafe "the primary checkout (on $cur) has uncommitted changes" "git -C $CS_ROOT status"; return 0; fi
  h="$(_co_wts_on "$base" "$CS_ROOT" all | head -n1)"
  if [ -n "$h" ]; then _cs_unsafe "$base is checked out in $h" "git -C $h status"; return 0; fi
  if ! git fetch -q origin "$base" >/dev/null 2>&1; then
    _cs_unsafe "git fetch origin $base failed" "git -C $CS_ROOT fetch origin $base"; return 0
  fi
  if ! git rev-parse -q --verify "refs/heads/$base" >/dev/null 2>&1 || ! git rev-parse -q --verify "refs/remotes/origin/$base" >/dev/null 2>&1; then
    _cs_unsafe "no local $base or origin/$base to compare" "git -C $CS_ROOT branch -a --list '*$base'"; return 0
  fi
  if ! _cs_anc "refs/heads/$base" "refs/remotes/origin/$base"; then
    _cs_unsafe "local $base has commits not on origin/$base (unpushed)" \
      "git log --oneline origin/$base..$base && git branch salvage/$base $base"; return 0
  fi
  CS_C=safe; CS_X="git branch -f $base origin/$base"
  CS_W="local $base is behind origin/$base (a fast-forward), checked out nowhere; the primary stays on $cur"
  [ "$CS_CLEAN" = 1 ] || return 0
  if git branch -f "$base" "origin/$base" >/dev/null 2>&1; then _cs_cleaned sync "$base" "$CS_W"; CS_RESOLVED=1; return 0; fi
  _cs_unsafe "git branch -f $base origin/$base refused" "git -C $CS_ROOT status"
}

# _cs_current_done — 0 when ## Current's item line names CS_ITEM at status: done.
_cs_current_done() {
  local line
  line="$(_co_current_line "$CS_RF")"
  [ -n "$line" ] || return 1
  printf '%s\n' "$line" | CS_I="${CS_ITEM#./}" awk 'BEGIN{FS=" [|] "} {sub(/^- /,"")
    for (i = 1; i <= NF; i++) { if (index($i, "item: ") == 1) it = substr($i, 7); if (index($i, "status: ") == 1) st = substr($i, 9) }
    sub(/^\.\//, "", it); sub(/[[:space:]]+$/, "", st)
    exit !(it == ENVIRON["CS_I"] && st == "done") }'
}

closeout_settle() {
  local rf="" item="" pr="" cleanup=ask sid="" mark=0 bad="" tab=$'\t' opt v only="" only_set=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      # A value-taking flag never swallows the next flag: `--cleanup --record-marker` is ask + marker.
      --pr|--cleanup|--session-id|--only-step)
        opt="$1"; v=""
        if [ "$#" -ge 2 ]; then case "$2" in --*) ;; *) v="$2"; shift ;; esac; fi
        case "$opt" in
          --pr) pr="$v" ;;
          --session-id) sid="$v" ;;
          --only-step) only="$only${only:+,}$v"; only_set=1 ;;
          --cleanup) case "$v" in auto|ask) cleanup="$v" ;; *) cleanup=ask ;; esac ;;
        esac
        shift ;;
      --record-marker) mark=1; shift ;;
      --*) bad="unknown argument $1"; shift ;;
      *) if [ -z "$rf" ]; then rf="$1"; elif [ -z "$item" ]; then item="$1"; else bad="unexpected argument $1"; fi; shift ;;
    esac
  done
  [ -n "$rf" ] && [ -n "$item" ] || bad="${bad:-missing <runfile> or <item>}"
  if [ -n "$bad" ]; then
    printf 'leftover\t-\t%s\t%s\tguard\tcloseout-settle: %s\tunsafe — closeout-settle was called wrongly, so nothing was classified\t%s\n' \
      "${item:--}" "${pr:--}" "$bad" "automate-helpers.sh closeout-settle <runfile> <item> --pr <pr_url>"
    return 0
  fi
  CS_ITEM="$item"; CS_PR="$pr"; CS_RUN="$(basename "$rf" .md)"
  local rf_dir
  if [ -f "$rf" ] && rf_dir="$(cd "$(dirname "$rf")" 2>/dev/null && pwd -P)"; then
    CS_RF="$rf_dir/$(basename "$rf")"
    CS_ROOT="$(git -C "$rf_dir" rev-parse --show-toplevel 2>/dev/null)"
    if [ -n "$CS_ROOT" ] && CS_ROOT="$(cd "$CS_ROOT" 2>/dev/null && pwd -P)" && cd "$CS_ROOT" 2>/dev/null; then :
    else CS_ROOT=""; CS_STATE_ERR="the run file's checkout is unreadable"; fi
  else
    CS_RF=""; CS_STATE_ERR="run file not found: $rf"
  fi

  # 1. complete vs leftover — closeout-classify, unchanged.
  local input cls crc
  input="$(cat)"
  local cargs=(--run "$CS_RUN" --item "$item")
  [ -n "$pr" ] && cargs+=(--pr "$pr")
  [ -n "$CS_RF" ] && cargs+=(--record "$CS_RF")
  cls="$(printf '%s\n' "$input" | bash "$HERE/automate-helpers.sh" closeout-classify "${cargs[@]}" 2>/dev/null)"; crc=$?
  if [ "$crc" -ne 0 ] || [ -z "$cls" ]; then
    cls="leftover$tab$CS_RUN$tab$item$tab${pr:--}${tab}classify${tab}closeout-classify exited $crc$([ -n "$cls" ] || printf ' with no answer')"
  fi
  local rows="" held="" l
  while IFS= read -r l; do
    case "$l" in
      "leftover$tab"*) rows="$rows$l"$'\n' ;;
      "run_lock_held$tab"*) held="$held$l"$'\n' ;;
    esac
  done <<EOF
$cls
EOF
  if [ -z "$rows" ] && [ -z "$held" ] && [ "$cls" != complete ]; then
    rows="leftover$tab$CS_RUN$tab$item$tab${pr:--}${tab}classify${tab}closeout-classify gave no verdict"$'\n'
  fi

  # 2–3. classify each row; clean the safe ones under auto, under the run lock.
  local noclean="safe, not cleaned under ask"
  case "$cleanup" in auto) [ -n "$CS_STATE_ERR" ] || CS_CLEAN=1 ;; esac
  if [ -n "$held" ]; then CS_CLEAN=0; noclean="safe, not cleaned: a live process holds the run lock"; fi
  if [ "$CS_CLEAN" = 1 ] && [ -n "$rows" ]; then
    local lk lrc
    # closeout's own acquire/release pair (_co_lock_acquire / co_release, closeout.sh).
    CO_ROOT="$CS_ROOT"; CO_OWNER="automate-closeout:$CS_RUN"
    lk="$(_co_lock_acquire "$CO_ROOT" "$CO_OWNER" "$sid" 2>/dev/null)"; lrc=$?
    if [ "$lrc" -eq 0 ]; then CO_LOCKED=1; trap co_release EXIT
    else
      CS_CLEAN=0; noclean="safe, not cleaned: the run lock was held"
      echo "closeout-settle: not cleaned — run lock held ($(_cs_tidy "$(printf '%s\n' "$lk" | head -n1)"))"
    fi
  fi
  local out="" first="" f1 f2 f3 f4 step detail cl cmd why clean_all="$CS_CLEAN" rnc
  while IFS="$tab" read -r f1 f2 f3 f4 step detail; do
    [ "$f1" = leftover ] || continue
    # --only-step: a row whose step is not listed is never cleaned (the owner did not choose it)
    CS_CLEAN="$clean_all"; rnc="$noclean"
    if [ "$only_set" = 1 ]; then
      case ",$only," in *",$step,"*) ;; *) CS_CLEAN=0; rnc="safe, not cleaned: not selected (--only-step)" ;; esac
    fi
    _cs_rule "$step" "$detail"
    CS_KIND="$step"; CS_NAME="$item"; CS_RESOLVED=0
    if [ -n "$CS_STATE_ERR" ]; then
      _cs_unsafe "$CS_STATE_ERR" "ls -l ${CS_RF:-$rf}"
    else
      case "$CS_RULE" in
        probe_worktree) _cs_probe_worktree </dev/null ;;
        probe_branch)   _cs_probe_branch </dev/null ;;
        probe_sync)     _cs_probe_sync </dev/null ;;
        *) _cs_unsafe "$(_cs_fill "$CS_WHY")" "$(_cs_fill "$CS_CMD")" ;;
      esac
    fi
    [ "$CS_RESOLVED" = 1 ] && continue
    cmd="$(_cs_tidy "${CS_X:--}")"
    if [ "$CS_C" = safe ]; then cl=safe; why="$rnc"
    else why="$(_cs_tidy "$CS_W")"; cl="unsafe — $why"; fi
    out="$out$f1$tab$f2$tab$f3$tab$f4$tab$step$tab$detail$tab$cl$tab$cmd"$'\n'
    [ -n "$first" ] || first="$(_cs_tidy "$CS_KIND $CS_NAME — $why; to salvage: $cmd" | cut -c1-200)"
  done <<EOF
$rows
EOF
  CS_CLEAN="$clean_all"
  co_release; trap - EXIT
  [ -z "$out" ] || printf '%s' "$out"
  [ -z "$held" ] || printf '%s' "$held"

  # --record-marker: written / removed / not written (the ## Current gate lives here).
  if [ "$mark" = 1 ]; then
    if [ -z "$CS_RF" ]; then
      echo "closeout-settle: marker not written — run file not found"
    else
      local mk tmp; mk="$(dirname "$CS_RF")/$CS_RUN.closeout-leftover"
      if [ -n "$held" ]; then :
      elif [ -z "$out" ]; then
        if [ -f "$mk" ] && rm -f "$mk" 2>/dev/null; then echo "closeout-settle: marker removed — $mk"; fi
      elif _cs_current_done; then
        tmp="$mk.tmp.$$"
        if { printf '%s\n' "$first"; printf '%s' "$out"; } > "$tmp" 2>/dev/null && mv -f "$tmp" "$mk" 2>/dev/null; then
          echo "closeout-settle: marker written — $mk"
        else
          rm -f "$tmp" 2>/dev/null; echo "closeout-settle: marker not written — $mk is not writable"
        fi
      else
        echo "closeout-settle: marker not written — ## Current not done (the next closeout retries)"
      fi
    fi
  fi
  if [ -z "$out" ] && [ -z "$held" ]; then echo complete; fi
  return 0
}
