#!/usr/bin/env bash
# make-state.sh — builds ONE close-out leftover case's scratch repo state (cases.tsv beside this file
# names every case and its expected outcome). The shared fixture of the close-out leftover handler:
# the helper suite (test-automate-helpers.d/21-closeout-settle.sh), sequential SYNC
# (test-automate-next-step.sh), the merge watcher (test-automate-trail.sh) and lane-convert-ready
# (test-automate-lanes.sh) each build a case with this script, drive the REAL `closeout` through their
# own caller, and assert the cases.tsv row for it — one state, one expected class, every path.
#
# USAGE   bash make-state.sh <case> <dir>
#   <dir> must not exist yet (or be empty); everything is created inside it:
#     origin.git/   a bare origin (HEAD main)
#     primary/      the primary clone: README + `.gitignore` (`.supervisor/`), the requirement, the run
#                   file `.supervisor/automate/<run_id>.md` (Queue `- [ ] <item>`, `## Current` naming the
#                   item at `awaiting_merge` with the PR), a done brief pointing at the item (every case
#                   but stamp-no-done-brief), and the case's git state below
#     merger/       a second clone that pushed the PR head (and any later fix commit) and squash-merged it
#     wt-pr/        the PR head branch's linked worktree (worktree cases only)
#     bin/gh        a stub `gh`: `auth status` 0; `pr view` prints gh/pr.json (exit 1 while
#                   gh/pr-view-fail exists); `pr list` `[]`; `pr create` a fixed URL; `repo view` main;
#                   `api …/compare/…` prints gh/compare.json, or exits 1 without one;
#                   `--jq <expr>` is applied with jq; every call appended to gh/argv.log
#   stdout: `KEY=<value>` lines (printf %q, so `eval "$(bash make-state.sh …)"` is safe):
#     CL_ROOT CL_ORIGIN CL_RF CL_RF_REL CL_RUN_ID CL_ITEM CL_PR CL_HEAD_REF CL_HEAD_OID CL_BASE CL_WT
#     CL_GH CL_GH_DIR. Use it with LOOMWRIGHT_GH_BIN="$CL_GH" (or PATH="$(dirname "$CL_GH"):$PATH").
#   exit 0 built; 2 usage error or an unknown case; 1 a git step failed (the message names it).
#
# CASES (the PR head branch is feature/x; M = the merged headRefOid):
#   stale-branch         local feature/x at A; a fix commit B pushed on top from merger, M = B (A is an
#                        ancestor of M); no worktree; primary on main, clean
#   clean-worktree       as stale-branch, and feature/x checked out (at A) in the clean worktree wt-pr
#   dirty-worktree       as clean-worktree, with an uncommitted change in wt-pr
#   unpushed-branch      M = A; local feature/x then gains a commit C that is on no remote
#   sync-other-branch    M = A; local feature/x deleted; primary on branch `other`, clean; local main
#                        behind origin/main (a fast-forward)
#   base-ahead           as sync-other-branch, but local main carries a commit origin/main lacks
#   stamp-no-done-brief  M = A, local feature/x at A, primary on main — every git step completes; no done
#                        brief points at the item, so closeout's stamp step is left over
#   The updated-* cases: after A was pushed, main moved, the owner clicked GitHub's "Update branch" (M = a merge
#   of main into A, made in merger) and merged; the head branch is deleted on the origin, whose refs/pull/7/head
#   holds M. The primary's fetch never brings M in on its own, except where a merge commit puts M on main.
#   updated-merge        merged by a merge commit; local feature/x at A
#   updated-squash       squash-merged; local feature/x at A
#   updated-unpushed     squash-merged; local feature/x gained a commit C that is on no remote
#   updated-no-fetch     squash-merged; the origin has no refs/pull/7/head and no M at all, so no fetch can
#                        succeed; `gh api …/compare/M...A` answers (gh/compare.json) that A is behind M
#   updated-no-read      as updated-no-fetch, and the compare fails too
set -uo pipefail

case_name="${1:-}"; dir="${2:-}"
if [ -z "$case_name" ] || [ -z "$dir" ]; then echo "usage: make-state.sh <case> <dir>" >&2; exit 2; fi
case "$case_name" in
  stale-branch|clean-worktree|dirty-worktree|unpushed-branch|sync-other-branch|base-ahead|stamp-no-done-brief) ;;
  updated-merge|updated-squash|updated-unpushed|updated-no-fetch|updated-no-read) ;;
  *) echo "make-state.sh: unknown case: $case_name" >&2; exit 2 ;;
esac
if [ -e "$dir" ] && [ -n "$(ls -A "$dir" 2>/dev/null)" ]; then echo "make-state.sh: $dir is not empty" >&2; exit 2; fi
mkdir -p "$dir" || exit 1
dir="$(cd "$dir" && pwd -P)" || exit 1

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
export GIT_CONFIG_NOSYSTEM=1
die() { echo "make-state.sh: $*" >&2; exit 1; }
g() { git -C "$1" "${@:2}" >/dev/null 2>&1 || die "git -C $1 ${*:2} failed"; }

RUN_ID="automate-2026-01-01-000000"
ITEM=".supervisor/requirements/f/01-a.md"
PR="https://github.com/acme/widgets/pull/7"
HB="feature/x"
O="$dir/origin.git"; P="$dir/primary"; MG="$dir/merger"; WT=""

git init -q --bare "$O" || die "git init origin"
g "$O" symbolic-ref HEAD refs/heads/main
git clone -q "$O" "$P" >/dev/null 2>&1 || die "git clone primary"
g "$P" symbolic-ref HEAD refs/heads/main
printf '.supervisor/\n' > "$P/.gitignore"; echo "base readme" > "$P/README"
g "$P" add .gitignore README
g "$P" commit -qm init
g "$P" push -q origin main
g "$P" remote set-head origin main
mkdir -p "$P/.supervisor/automate" "$P/.supervisor/requirements/f" "$P/.supervisor/jobs/done"
printf '# req a\n' > "$P/$ITEM"
if [ "$case_name" != stamp-no-done-brief ]; then
  printf '# Brief\n## Environment\n- **Source requirement:** %s\n' "$ITEM" > "$P/.supervisor/jobs/done/brief-a.md"
fi
cat > "$P/.supervisor/automate/$RUN_ID.md" <<RF
# Automate Run: closeout-leftover fixture ($case_name)
## Status: paused
## Queue
- [ ] $ITEM
## Current
- item: $ITEM | status: awaiting_merge | pr: $PR | branch: $HB
- pause_reason: awaiting_merge
## Progress
- 2026-01-01T00:00:00Z picked $ITEM
RF

# The PR head A, pushed.
g "$P" checkout -q -b "$HB"
echo feat > "$P/feat.txt"; g "$P" add feat.txt; g "$P" commit -qm feat
g "$P" push -q origin "$HB"
git clone -q "$O" "$MG" >/dev/null 2>&1 || die "git clone merger"
case "$case_name" in
  stale-branch|clean-worktree|dirty-worktree)
    # A fix commit B lands on the PR from elsewhere (a drain's push): M = B, local feature/x stays at A.
    g "$MG" checkout -q "$HB"
    echo fix >> "$MG/feat.txt"; g "$MG" commit -qam fix
    g "$MG" push -q origin "$HB" ;;
esac
g "$MG" fetch -q origin
M="$(git -C "$MG" rev-parse "refs/remotes/origin/$HB" 2>/dev/null)" || die "no merged head"
A="$M"
case "$case_name" in
  updated-*)
    g "$MG" checkout -q main
    echo moved > "$MG/moved.txt"; g "$MG" add moved.txt; g "$MG" commit -qm "main moved"
    g "$MG" push -q origin main
    g "$MG" checkout -q "$HB"
    g "$MG" merge -q --no-ff -m "Merge branch 'main' into $HB" main
    M="$(git -C "$MG" rev-parse HEAD)"
    case "$case_name" in updated-no-*) ;; *) g "$MG" push -q origin "$M:refs/pull/7/head" ;; esac
    g "$MG" push -q origin --delete "$HB" ;;
esac
# The merge on origin/main: a squash (a new commit, never the branch tip), or updated-merge's merge commit.
g "$MG" checkout -q main
if [ "$case_name" = updated-merge ]; then g "$MG" merge -q --no-ff -m "Merge pull request #7" "$M"
else
  git -C "$MG" merge -q --squash "$M" >/dev/null 2>&1 || die "squash merge"
  g "$MG" commit -qm "feat (#7)"
fi
g "$MG" push -q origin main
g "$P" checkout -q main
case "$case_name" in
  updated-*) ;;               # M stays out of this clone: nobody has fetched since the owner's merge
  *) g "$P" fetch -q origin ;; # M is now an object of this clone (origin/feature/x)
esac

case "$case_name" in
  clean-worktree|dirty-worktree)
    WT="$dir/wt-pr"; g "$P" worktree add -q "$WT" "$HB"
    [ "$case_name" = dirty-worktree ] && echo dirty >> "$WT/feat.txt" ;;
  unpushed-branch|updated-unpushed)
    g "$P" checkout -q "$HB"
    echo local >> "$P/feat.txt"; g "$P" commit -qam "local only"
    g "$P" checkout -q main ;;
  sync-other-branch|base-ahead)
    g "$P" branch -D "$HB"
    if [ "$case_name" = base-ahead ]; then
      echo local > "$P/local.txt"; g "$P" add local.txt; g "$P" commit -qm "local base commit"
    fi
    g "$P" checkout -q -b other ;;
esac

# The stub gh (its state dir baked in, so no environment is needed).
GHD="$dir/gh"; mkdir -p "$dir/bin" "$GHD"; : > "$GHD/argv.log"
jq -n --arg u "$PR" --arg o "$M" --arg h "$HB" \
  '{number: 7, url: $u, state: "MERGED", mergedAt: "2026-01-01T00:00:00Z", headRefName: $h, headRefOid: $o, baseRefName: "main", title: "feat", body: ""}' \
  > "$GHD/pr.json" || die "jq unavailable"
[ "$case_name" != updated-no-fetch ] || jq -n --arg m "$M" --arg a "$A" \
  '{status: "behind", ahead_by: 0, behind_by: 2, base_commit: {sha: $m}, merge_base_commit: {sha: $a}}' > "$GHD/compare.json"
cat > "$dir/bin/gh" <<STUB
#!/usr/bin/env bash
GHD="$GHD"
STUB
cat >> "$dir/bin/gh" <<'STUB'
echo "$*" >> "$GHD/argv.log"
jqx=""; prev=""
for a in "$@"; do [ "$prev" = "--jq" ] && jqx="$a"; prev="$a"; done
emit() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
case "${1:-} ${2:-}" in
  "auth status") exit 0 ;;
  "pr view") [ -f "$GHD/pr-view-fail" ] && exit 1; emit < "$GHD/pr.json" ;;
  "pr list") echo '[]' | emit ;;
  "api "*/compare/*) [ -f "$GHD/compare.json" ] || exit 1; emit < "$GHD/compare.json" ;;
  "pr create") echo "https://github.com/acme/widgets/pull/99" ;;
  "repo view") echo '{"defaultBranchRef":{"name":"main"}}' | emit ;;
  *) : ;;
esac
exit 0
STUB
chmod +x "$dir/bin/gh"

for kv in "CL_ROOT=$P" "CL_ORIGIN=$O" "CL_RF=$P/.supervisor/automate/$RUN_ID.md" "CL_RF_REL=.supervisor/automate/$RUN_ID.md" \
  "CL_RUN_ID=$RUN_ID" "CL_ITEM=$ITEM" "CL_PR=$PR" "CL_HEAD_REF=$HB" "CL_HEAD_OID=$M" "CL_HEAD_TIP=$A" "CL_BASE=main" "CL_WT=$WT" \
  "CL_GH=$dir/bin/gh" "CL_GH_DIR=$GHD"; do
  printf '%s=%q\n' "${kv%%=*}" "${kv#*=}"
done
exit 0
