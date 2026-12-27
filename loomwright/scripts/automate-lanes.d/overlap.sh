# automate-lanes.d/overlap.sh — sourced by automate-lanes.sh (see its header). MERGE OVERLAP (Loomwright Studio
# D80): before a PR merges into a repo's base branch, compare its changed files with every live lane's files, so a
# merge from another checkout never silently breaks a running parallel wave. Mechanism only: what a hit does
# (warn / refuse / off) is the owner's per-repo policy, read here and never set by an agent.
#
# Reuses scope.sh's lane readers — _lanes_sg_brief (the lane's saved brief) and _lanes_sg_set (_lanes_declared: the
# item's Touches as the planner reserved them plus the brief's paths, `changelog.d/` exempt) — and readiness.sh's one
# path matcher, _lanes_is_declared. It copies none of them.
#
# STATE (outside every checkout, so any clone of the repo reads the same thing and /automate's byte-for-byte
# `.supervisor/config.json` backup/restore can never revert it). Resolved per call, in this order:
#   1. $LOOMWRIGHT_MERGE_OVERLAP_DIR when non-empty (the test seam);
#   2. HERMETIC REDIRECT — HERMETIC_TEST_ENV=1: $HERMETIC_SHIM_DIR/merge-overlap (unavailable when that is not a
#      directory: nothing is written, every reader sees nothing — never $HOME);
#   3. $HOME/.claude/loomwright/merge-overlap (an empty HOME is unavailable).
# Under it:
#   live-waves/<parent_run_id>.json  {schema_version: 1, repo, primary, parent_run_id, base, written_at}: written by
#                                    lane-create (every lane, idempotent), removed by fleet-closeout once the parent
#                                    is finalized. A reader never trusts it: an entry is LIVE only when the primary
#                                    exists, the parent run file is not `## Status: done`, the lane table exists and
#                                    at least one lane is live (below); otherwise it is reported `stale` with why and
#                                    left for /janitor. All writes are fail-SAFE and never change the caller.
#   policy/<owner>__<name>.json      {schema_version: 1, repo, mode, simple: {max_files, max_hunks, max_hunk_lines},
#                                    set_at, owner_command}: the owner's policy for one repo. Absent ⇒ `warn` (source default). An unreadable file or an unknown mode
#                                    reads `warn` with a note (never `off`, never `refuse`).
#
# A LIVE LANE is a lane-table row (the last row per lane) whose state is not removed / abandoned, whose directory
# exists and whose own run file does not read `## Status: done`.
#
# merge-overlap <pr> [--repo <owner/name>] [--root <primary>]... [--json] [--budget <s>]   READ-ONLY.
#   <pr> is a number or a https://github.com/<owner>/<name>/pull/<n> URL. The repo is the URL's, else --repo, else
#   the cwd checkout's `origin`. Waves: every live-waves entry of that repo, plus each --root primary's lane tables,
#   deduplicated; only a wave whose base branch is the PR's base counts. A wave whose own PR this is (a lane PR in
#   its lane runs' `## Current`, or a wave PR in its parent's `wave built` lines, by recorded number; or, before the
#   lane's run file records it, the PR of a branch the lane itself pushed: _lanes_ov_own_by_branch) is skipped. Per live lane, the shared files are the PR's files inside the lane's declared ∪ changed
#   set; a shared path listed in <primary>/.agent/generated-files.tsv is `regenerated` instead (wave-build
#   regenerates it). For a lane with shared files and a commit of its own, `git merge-tree --write-tree` of the PR
#   head and the lane head, in a scratch bare repo borrowing the lane's objects (nothing written to the lane),
#   gives `conflict: yes | no | unknown`. Every network read (the PR, its files, the PR head fetch) shares ONE
#   budget (--budget, default $LOOMWRIGHT_MERGE_OVERLAP_BUDGET_S, else 10 s); running out reads unreadable.
#   Text: one `overlap — …` / `unreadable — …` / `stale — …` line per finding, then ONE summary line. --json: the
#   MERGE_OVERLAP_JSON v1 document (docs/result-schemas/merge-overlap-json.md, the one authority for its keys).
#   Exit 0 for every state; 1 on usage.
#   A real conflict is GRADED (D80: a conflict is not rigid, git resolves most of them): `git merge-tree` already
#   wrote each conflicted file with its markers into the scratch repo, so each file's hunk count and largest hunk
#   are read from there, and the conflict is `simple` within the owner's line (`simple` in the policy file, default
#   at most 2 files, 3 hunks, 20 lines a hunk) or `complex` beyond it or for a binary / delete conflict. The grade is
#   a measure, not a verdict: one small hunk can still be a semantic clash, so every file is listed.
# merge-overlap-policy get [--repo <owner/name>] [--json]          the repo's mode and where it came from.
# merge-overlap-policy set <warn|refuse|off> [--simple-max-files N] [--simple-max-hunks N] [--simple-max-hunk-lines N]
#   [--repo <owner/name>] --owner-command '<cmd>'
#   The ONE writer of the mode and the simple/complex line; a threshold it is not given keeps its current value.
# merge-overlap-policy accept <pr> [--repo <owner/name>] --owner-command '<cmd>'
#   The owner's go-ahead for ONE PR that `refuse` denied: policy/accept/<owner>__<name>-<pr>.json, which the merge guard
#   (guard-merge-overlap.sh) consumes on that PR's next merge, recording `merge-overlap: owner accepted PR #<pr> over
#   <lanes>` on each overlapping wave's coordinator run file. No owner command ⇒ `merge-overlap-policy: BLOCKED — no owner-invoked command — need the owner`,
#   exit 3, nothing written. An unknown mode or an unreadable repo ⇒ exit 1, nothing written.

_lanes_ov_dir() {
  if [ -n "${LOOMWRIGHT_MERGE_OVERLAP_DIR:-}" ]; then printf '%s' "$LOOMWRIGHT_MERGE_OVERLAP_DIR"; return 0; fi
  if [ "${HERMETIC_TEST_ENV:-}" = 1 ]; then
    [ -n "${HERMETIC_SHIM_DIR:-}" ] && [ -d "$HERMETIC_SHIM_DIR" ] || return 1
    printf '%s' "$HERMETIC_SHIM_DIR/merge-overlap"; return 0
  fi
  [ -n "${HOME:-}" ] || return 1
  printf '%s' "$HOME/.claude/loomwright/merge-overlap"
}

# _lanes_ov_slug <url> — owner/name of a GitHub remote or PR URL (https or ssh); nothing when it is not one.
_lanes_ov_slug() {
  printf '%s' "${1:-}" | sed -nE 's#^(https?://|ssh://)?([^@/]*@)?github\.com[:/]([^/]+)/([^/]+)$#\3/\4#p; s#^(https?://|ssh://)?([^@/]*@)?github\.com[:/]([^/]+)/([^/]+)/pull/[0-9]+/?$#\3/\4#p' \
    | sed 's#\.git$##' | head -1
}
_lanes_ov_repo_of() { _lanes_ov_slug "$(git -C "$1" remote get-url origin 2>/dev/null)"; }

# _lanes_ov_policy <repo> — prints `<mode><TAB><source><TAB><max files><TAB><max hunks><TAB><max hunk lines><TAB><note>`
# (source: config | default; the note last, so an empty one shifts nothing under a whitespace IFS).
_lanes_ov_policy() {
  local d f m t
  d="$(_lanes_ov_dir)" || { printf 'warn\tdefault\t%s\tpolicy store unavailable' "$OV_SIMPLE_DEFAULT"; return 0; }
  f="$d/policy/$(printf '%s' "$1" | sed 's#/#__#').json"
  [ -e "$f" ] || { printf 'warn\tdefault\t%s\t' "$OV_SIMPLE_DEFAULT"; return 0; }
  m="$(jq -r '.mode // empty' "$f" 2>/dev/null)" || m=""
  t="$(_lanes_ov_simple_of "$f")"
  case "$m" in
    warn|refuse|off) printf '%s\tconfig\t%s\t' "$m" "$t" ;;
    '') printf 'warn\tdefault\t%s\tpolicy file unreadable: %s' "$OV_SIMPLE_DEFAULT" "$f" ;;
    *) printf 'warn\tdefault\t%s\tpolicy mode not understood: %s' "$t" "$m" ;;
  esac
}

# The owner's line between a `simple` and a `complex` conflict (Studio D80): a conflict is simple when it has at most
# max_files conflicted files, at most max_hunks conflict hunks in all, and no hunk longer than max_hunk_lines lines
# (both sides counted); a conflicted file with no text hunk (binary, modify/delete) is always complex. Defaults below;
# the policy file's `simple` object overrides each one it sets to a whole number. Printed as files<TAB>hunks<TAB>lines.
OV_SIMPLE_DEFAULT="$(printf '2\t3\t20')"
_lanes_ov_simple_of() {
  jq -r '[(.simple.max_files | if type == "number" and . >= 0 and floor == . then . else 2 end),
          (.simple.max_hunks | if type == "number" and . >= 0 and floor == . then . else 3 end),
          (.simple.max_hunk_lines | if type == "number" and . >= 0 and floor == . then . else 20 end)] | @tsv' "$1" 2>/dev/null \
    || printf '%s' "$OV_SIMPLE_DEFAULT"
}

# _lanes_ov_grade <conflict> <detail file> <max files> <max hunks> <max lines> — clean | simple | complex | unknown, or
# null when the conflict was not read. <detail file>: path<TAB>hunks<TAB>largest hunk lines per conflicted file.
_lanes_ov_grade() {
  case "$1" in null) echo null; return 0 ;; no) echo clean; return 0 ;; yes) ;; *) echo unknown; return 0 ;; esac
  [ -s "$2" ] || { echo unknown; return 0; }
  awk -F'\t' -v mf="$3" -v mh="$4" -v ml="$5" '{ n++; h += $2; if ($2 == 0 || $3 > ml) c = 1 }
    END { print ((c || n > mf || h > mh) ? "complex" : "simple") }' "$2"
}

# _lanes_ov_index_write <primary> <parent> — record (or refresh) the live-wave entry. Fail-SAFE: never prints, never
# fails the caller.
_lanes_ov_index_write() {
  local p="$1" parent="$2" d repo base tmp
  d="$(_lanes_ov_dir)" || return 0
  repo="$(_lanes_ov_repo_of "$p")"; [ -n "$repo" ] || return 0
  base="$(_lanes_base_of "$p" 2>/dev/null)" || base=""
  mkdir -p "$d/live-waves" 2>/dev/null || return 0
  tmp="$d/live-waves/.$parent.json.$$"
  jq -n -c --arg r "$repo" --arg p "$p" --arg id "$parent" --arg b "$base" --arg t "$(now_utc)" \
    '{schema_version: 1, repo: $r, primary: $p, parent_run_id: $id, base: (if $b == "" then null else $b end), written_at: $t}' \
    > "$tmp" 2>/dev/null && mv -f "$tmp" "$d/live-waves/$parent.json" 2>/dev/null
  rm -f "$tmp" 2>/dev/null
  return 0
}
# _lanes_ov_index_clear <parent> <primary> — remove the entry when it names <primary>. Fail-SAFE.
_lanes_ov_index_clear() {
  local d f
  d="$(_lanes_ov_dir)" || return 0
  f="$d/live-waves/$1.json"
  [ -f "$f" ] || return 0
  [ "$(jq -r '.primary // empty' "$f" 2>/dev/null)" = "$2" ] && rm -f "$f" 2>/dev/null
  return 0
}

# _lanes_ov_run <out> <deadline epoch> <cmd>… — run <cmd> with stdout to <out> until it ends or the deadline passes
# (TERM, then KILL). Returns its exit code, 124 on the deadline. No `timeout` on macOS, so it polls.
_lanes_ov_run() {
  local out="$1" dl="$2" p; shift 2
  [ "$(date +%s)" -lt "$dl" ] || return 124
  "$@" > "$out" 2>/dev/null </dev/null &
  p=$!
  while kill -0 "$p" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$dl" ]; then
      kill -TERM "$p" 2>/dev/null; sleep 0.2; kill -KILL "$p" 2>/dev/null; wait "$p" 2>/dev/null; return 124
    fi
    sleep 0.1
  done
  wait "$p"
}

# _lanes_ov_pr_num <url> — the number of a /pull/<n> URL.
_lanes_ov_pr_num() { printf '%s' "${1:-}" | sed -nE 's#.*/pull/([0-9]+).*#\1#p' | head -1; }

# _lanes_ov_live_lanes <table> — `lane<TAB>path<TAB>item<TAB>run_id` of every LIVE lane (last row per lane).
_lanes_ov_live_lanes() {
  local tab l p i r
  tab="$(printf '\t')"
  awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ { if (!($1 in R)) O[++k] = $1; R[$1] = $0 }
    END { for (i = 1; i <= k; i++) { split(R[O[i]], c, "\t"); if (c[8] != "removed" && c[8] != "abandoned") print c[1] "\t" c[2] "\t" c[3] "\t" c[4] } }' "$1" 2>/dev/null \
    | while IFS="$tab" read -r l p i r; do
        [ -d "$p" ] || continue
        _lanes_rf_done "$p/.supervisor/automate/$r.md" && continue
        printf '%s\t%s\t%s\t%s\n' "$l" "$p" "$i" "$r"
      done
}

# _lanes_ov_own_prs <primary> <parent> <table> — the PR numbers this run owns, one per line: every table lane's
# `## Current` pr (removed lanes' salvaged run files are not read: a removed lane's PR is closed or merged) and every
# `wave built` line's wave PR and its `L<n> PR #<m>` lane PRs.
_lanes_ov_own_prs() {
  local tab l p r u
  tab="$(printf '\t')"
  awk -F'\t' '$1 ~ /^L[0-9][0-9]?$/ { print $2 "\t" $4 }' "$3" 2>/dev/null | env LC_ALL=C sort -u \
    | while IFS="$tab" read -r p r; do
        u="$(_lanes_ov_pr_num "$(_lanes_runfile_fields "$p/.supervisor/automate/$r.md" | cut -f3)")"
        [ -z "$u" ] || printf '%s\n' "$u"
      done
  awk '/^## / { sec = $0; next } sec == "## Progress" && /wave built/' "$1/.supervisor/automate/$2.md" 2>/dev/null \
    | grep -oE '/pull/[0-9]+|PR #[0-9]+' | grep -oE '[0-9]+'
}

# _lanes_ov_own_by_branch <repo> <primary> <live lanes> <base> <PR head branch> <PR head repo> — 0 when the PR is a live
# lane's own although that lane's run file records no PR yet (`## Current` learns it only when a phase hands back to the
# driver; run automate-2026-12-17-202218 L31 / PR #1313). ALL of these, read network-free, else 1 (the warning stays):
#   - the PR's head repository is <repo> itself, and so is the primary's origin: a fork's same-named branch never matches;
#   - its head branch is the lane's: the run file's `branch:`, else the one checked out (never the base, never detached);
#   - the lane pushed it: its clone's origin/<branch> holds a commit that is not on origin/<base> and is in the lane's own
#     <branch>. An earlier attempt's PR on a reused branch name fails this; GitHub's "Update branch" does not break it.
_lanes_ov_own_by_branch() {
  local repo="$1" p="$2" live="$3" base="$4" hb="$5" hr="$6" tab l lp li lr br
  tab="$(printf '\t')"
  case "$hb" in ''|-|"$base") return 1 ;; esac
  repo="$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')"
  [ -n "$repo" ] && [ "$(printf '%s' "$hr" | tr '[:upper:]' '[:lower:]')" = "$repo" ] || return 1
  [ "$(_lanes_ov_repo_of "$p" | tr '[:upper:]' '[:lower:]')" = "$repo" ] || return 1
  while IFS="$tab" read -r l lp li lr; do
    [ -n "$l" ] || continue
    br="$(_lanes_runfile_branch "$lp/.supervisor/automate/$lr.md")"; [ -n "$br" ] || br="$(_lanes_checked_out_branch "$lp")"
    [ "$br" = "$hb" ] || continue
    git -C "$lp" merge-base --is-ancestor "refs/remotes/origin/$br" "refs/heads/$br" 2>/dev/null </dev/null || continue
    git -C "$lp" merge-base --is-ancestor "refs/remotes/origin/$br" "refs/remotes/origin/$base" 2>/dev/null </dev/null
    [ "$?" = 1 ] && return 0   # 1 = not on the base; anything else (128) is unreadable
  done <<<"$live"
  return 1
}

# _lanes_ov_lane_files <lane_dir> <item> <run_id> <base> <outdir> — writes <outdir>/declared and <outdir>/changed
# (changelog.d/ exempt; the changed set also drops the plugin's own .supervisor/ metadata and the lane's relay-hook
# .claude/settings.local.json) and sets OV_HEAD (the lane's own commit, empty when it has none) and OV_WHY (empty when
# both read). Network-free: the changed set is against the lane clone's own origin/<base>.
_lanes_ov_lane_files() {
  local d="$1" item="$2" run="$3" base="$4" o="$5" brief mb head
  OV_HEAD=""; OV_WHY=""; : > "$o/declared"; : > "$o/changed"
  brief="$(_lanes_sg_brief "$d" "$d/.supervisor/automate/$run.md")"
  [ -n "$brief" ] || brief="$(_lanes_sg_brief "$d" "$d/.supervisor/automate/$run.md" resumed)"
  if [ -n "$brief" ] && { [ ! -f "$brief" ] || [ ! -r "$brief" ]; }; then OV_WHY="brief ${brief#"$d"/} unreadable"; brief=""; fi
  if [ -z "$item" ] || [ "$item" = - ]; then OV_WHY="${OV_WHY:+$OV_WHY; }no item in the lane table"
  elif ! _lanes_sg_set "$d" "$item" "$brief" "$o/declared"; then OV_WHY="${OV_WHY:+$OV_WHY; }Touches unreadable (plan-waves --touches failed)"; fi
  if [ -z "$base" ]; then OV_WHY="${OV_WHY:+$OV_WHY; }base branch unreadable"; return 0; fi
  mb="$(git -C "$d" merge-base HEAD "origin/$base" 2>/dev/null)" || mb=""
  if [ -z "$mb" ]; then OV_WHY="${OV_WHY:+$OV_WHY; }no merge-base with origin/$base"; return 0; fi
  head="$(git -C "$d" rev-parse HEAD 2>/dev/null)" || head=""
  [ -n "$head" ] && [ "$head" != "$mb" ] && OV_HEAD="$head"
  { git -C "$d" diff --name-only "$mb" HEAD 2>/dev/null
    git -C "$d" status --porcelain --untracked-files=all 2>/dev/null | cut -c4- | sed 's/.* -> //; s/^"//; s/"$//'
  } | awk 'NF && !/^changelog\.d\// && !/^\.supervisor\// && $0 != ".claude/settings.local.json"' | env LC_ALL=C sort -u > "$o/changed"
  return 0
}

# _lanes_ov_conflict <lane_dir> <lane_head> <pr> <deadline> <scratch> — prints `yes`, `no` or `unknown — <why>`.
# A scratch bare repo borrows the lane's objects (objects/info/alternates) and fetches only the PR head, so nothing
# is written to the lane.
_lanes_ov_conflict() {
  local d="$1" head="$2" pr="$3" dl="$4" s="$5" url cd rc
  [ -n "$head" ] || { echo "unknown — the lane has no commit of its own yet"; return 0; }
  url="$(git -C "$d" remote get-url origin 2>/dev/null)" || { echo "unknown — lane origin unreadable"; return 0; }
  cd="$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || cd=""
  [ -d "$cd/objects" ] || { echo "unknown — lane objects unreadable"; return 0; }
  rm -rf "$s"; git init -q --bare "$s" 2>/dev/null || { echo "unknown — no scratch repo"; return 0; }
  printf '%s\n' "$cd/objects" > "$s/objects/info/alternates"
  _lanes_ov_run "$s.fetch" "$dl" git -C "$s" fetch -q --no-tags "$url" "+refs/pull/$pr/head:refs/ov/pr"; rc=$?
  case "$rc" in 0) ;; 124) echo "unknown — the time budget ran out fetching PR #$pr"; return 0 ;; *) echo "unknown — PR #$pr head fetch failed"; return 0 ;; esac
  git -C "$s" merge-tree --write-tree --name-only refs/ov/pr "$head" > "$s.mt" 2>/dev/null; rc=$?
  [ "$rc" != 1 ] || _lanes_ov_conflict_detail "$s" "$s.mt" > "$s.detail"
  case "$rc" in 0) echo no ;; 1) echo yes ;; 129) echo "unknown — git merge-tree --write-tree unavailable (git < 2.38)" ;; *) echo "unknown — merge-tree exit $rc" ;; esac
}

# _lanes_ov_conflict_detail <scratch repo> <merge-tree --name-only output> — path<TAB>hunks<TAB>largest hunk lines per
# conflicted file, read from the conflict-marked blob merge-tree wrote into the scratch repo. No blob (a delete side)
# or no marker (a binary file) ⇒ 0 hunks, which grades complex.
_lanes_ov_conflict_detail() {
  local s="$1" tree p
  tree="$(head -1 "$2")"
  sed -n '2,/^$/p' "$2" | sed '/^$/d' | while IFS= read -r p; do
    if git -C "$s" cat-file -e "$tree:$p" 2>/dev/null; then
      git -C "$s" cat-file -p "$tree:$p" 2>/dev/null | awk -v p="$p" 'BEGIN { h = 0; m = 0 }
        /^<<<<<<< / { h++; c = 1; n = 0; next } /^>>>>>>> / { if (n > m) m = n; c = 0; next } c && !/^=======$/ { n++ }
        END { printf "%s\t%d\t%d\n", p, h, m }'
    else printf '%s\t0\t0\n' "$p"; fi
  done
}

# _lanes_ov_wave_live <primary> <parent run id> — 0 when that wave is live (the primary exists, its parent run file is not
# `## Status: done`, its lane table exists and holds a live lane), with OV_LIVE set to its live lanes
# (lane<TAB>path<TAB>item<TAB>run file per line); else 1 with OV_STALE saying why. The ONE liveness rule of a wave.
_lanes_ov_wave_live() {
  local p="$1" parent="$2" t="$1/.supervisor/automate/$2.lanes"
  OV_LIVE=""; OV_STALE=""
  [ -d "$p" ] || { OV_STALE="the primary checkout is gone"; return 1; }
  [ -f "$p/.supervisor/automate/$parent.md" ] || { OV_STALE="no parent run file"; return 1; }
  if _lanes_rf_done "$p/.supervisor/automate/$parent.md"; then OV_STALE="the run is done"; return 1; fi
  [ -f "$t" ] || { OV_STALE="no lane table"; return 1; }
  OV_LIVE="$(_lanes_ov_live_lanes "$t" </dev/null)"
  [ -n "$OV_LIVE" ] || { OV_STALE="no live lane"; return 1; }
  return 0
}

lanes_merge_overlap() {
  local pr="" repo="" json=0 budget="${LOOMWRIGHT_MERGE_OVERLAP_BUDGET_S:-10}" roots=() a
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ "$#" -ge 2 ] || die "merge-overlap: --repo needs a value"; repo="$2"; shift 2 ;;
      --root) [ "$#" -ge 2 ] || die "merge-overlap: --root needs a value"; roots+=("$2"); shift 2 ;;
      --budget) [ "$#" -ge 2 ] || die "merge-overlap: --budget needs a value"; budget="$2"; shift 2 ;;
      --json) json=1; shift ;;
      -*) die "merge-overlap: unknown option $1 (usage: merge-overlap <pr> [--repo <owner/name>] [--root <primary>]... [--json] [--budget <s>])" ;;
      *) [ -z "$pr" ] || die "merge-overlap: unexpected argument $1"; pr="$1"; shift ;;
    esac
  done
  [ -n "$pr" ] || die "merge-overlap: usage: merge-overlap <pr> [--repo <owner/name>] [--root <primary>]... [--json] [--budget <s>]"
  case "$budget" in ''|*[!0-9]*) die "merge-overlap: --budget must be whole seconds" ;; esac
  case "$pr" in
    https://*) [ -n "$repo" ] || repo="$(_lanes_ov_slug "$pr")"; pr="$(_lanes_ov_pr_num "$pr")" ;;
    *[!0-9]*) die "merge-overlap: <pr> must be a number or a PR URL" ;;
  esac
  [ -n "$pr" ] || die "merge-overlap: <pr> must be a number or a PR URL"
  [ -n "$repo" ] || repo="$(_lanes_ov_repo_of "$PWD")"
  local tmp dl tab fail="" base="" prstate="" headref="" headrepo="" n=0 rc
  tmp="$(mktemp -d 2>/dev/null)" || { _lanes_ov_emit "$json" "$pr" "$repo" "" "no temp dir" "" "" "" "" 0; return 0; }
  dl=$(( $(date +%s) + budget )); tab="$(printf '\t')"
  local mode psrc pnote smf smh sml
  IFS="$(printf '\t')" read -r mode psrc smf smh sml pnote <<<"$(_lanes_ov_policy "$repo")"
  : > "$tmp/lanes.jsonl"; : > "$tmp/unread.jsonl"; : > "$tmp/stale.jsonl"; : > "$tmp/waves.jsonl"; : > "$tmp/text"
  # The waves FIRST, from local reads only: index entries of this repo, then each --root's lane tables
  # (deduplicated by primary + parent). No candidate at all ⇒ no_live_wave with NO network read, so a merge with no
  # wave anywhere (the common case) costs nothing.
  local d e p parent src t
  if [ -n "$repo" ]; then
    if d="$(_lanes_ov_dir)" && [ -d "$d/live-waves" ]; then
      for e in "$d"/live-waves/*.json; do
        [ -f "$e" ] || continue
        [ "$(jq -r '.repo // empty' "$e" 2>/dev/null)" = "$repo" ] || continue
        printf '%s\t%s\tindex\t%s\n' "$(jq -r '.primary // empty' "$e")" "$(jq -r '.parent_run_id // empty' "$e")" "$(jq -r '.base // empty' "$e")" >> "$tmp/cand"
      done
    fi
    for p in ${roots[@]+"${roots[@]}"}; do
      p="$(cd "$p" 2>/dev/null && pwd -P)" || continue
      for t in "$p"/.supervisor/automate/*.lanes; do
        [ -f "$t" ] || continue
        printf '%s\t%s\troot\t\n' "$p" "$(basename "$t" .lanes)" >> "$tmp/cand"
      done
    done
  fi
  if [ -z "$repo" ]; then fail="the repo is unreadable (no --repo, no PR URL, no GitHub origin here)"
  elif [ ! -s "$tmp/cand" ]; then :
  else
    _lanes_ov_run "$tmp/meta" "$dl" "$LANES_GH" api "repos/$repo/pulls/$pr" --jq '[.base.ref, .state, (.head.ref // "-"), (.head.repo.full_name // "-")] | @tsv'; rc=$?
    if [ "$rc" = 0 ]; then IFS="$tab" read -r base prstate headref headrepo < "$tmp/meta"
    elif [ "$rc" = 124 ]; then fail="PR #$pr unreadable (the time budget ran out)"
    else fail="PR #$pr unreadable (gh api failed)"; fi
    if [ -z "$fail" ]; then
      _lanes_ov_run "$tmp/files.raw" "$dl" "$LANES_GH" api --paginate "repos/$repo/pulls/$pr/files" --jq '.[] | .filename, (.previous_filename // empty)'; rc=$?
      if [ "$rc" = 0 ]; then awk 'NF && !/^changelog\.d\//' "$tmp/files.raw" | env LC_ALL=C sort -u > "$tmp/files"
      elif [ "$rc" = 124 ]; then fail="PR #$pr files unreadable (the time budget ran out)"
      else fail="PR #$pr files unreadable (gh api failed)"; fi
    fi
  fi
  [ -n "$base" ] || [ -n "$fail" ] || [ ! -s "$tmp/cand" ] || fail="PR #$pr has no readable base branch"
  local wb own live polline mode psrc pnote mode_all="" l lp li lr shared regen cf w
  if [ -z "$fail" ] && [ -s "$tmp/cand" ]; then
    awk -F'\t' '!(($1 "\t" $2) in s) { s[$1 "\t" $2] = 1; print }' "$tmp/cand" > "$tmp/cand.u"
    while IFS="$tab" read -r p parent src wb; do
      t="$p/.supervisor/automate/$parent.lanes"
      if ! _lanes_ov_wave_live "$p" "$parent"; then [ "$src" = index ] && _lanes_ov_stale "$tmp" "$parent" "$p" "$OV_STALE"; continue; fi
      live="$OV_LIVE"
      [ -n "$wb" ] || wb="$(_lanes_base_of "$p" 2>/dev/null </dev/null)" || wb=""
      if [ -z "$wb" ]; then
        jq -n -c --arg w "$parent" '{run: $w, lane: null, why: "the wave base branch is unreadable"}' >> "$tmp/unread.jsonl"
        printf 'unreadable — %s: the wave base branch is unreadable\n' "$parent" >> "$tmp/text"; continue
      fi
      [ "$wb" = "$base" ] || continue
      own="$(_lanes_ov_own_prs "$p" "$parent" "$t" </dev/null | grep -xF "$pr")"
      [ -n "$own" ] || ! _lanes_ov_own_by_branch "$repo" "$p" "$live" "$base" "$headref" "$headrepo" || own="$pr"
      jq -n -c --arg w "$parent" --arg p "$p" --arg s "$src" --argjson own "$([ -n "$own" ] && echo true || echo false)" \
        '{parent_run_id: $w, primary: $p, found_by: $s, own_pr: $own}' >> "$tmp/waves.jsonl"
      [ -z "$own" ] || continue
      n=$((n + 1))
      while IFS="$tab" read -r l lp li lr; do
        [ -n "$l" ] || continue
        mkdir -p "$tmp/$parent.$l"
        _lanes_ov_lane_files "$lp" "$li" "$lr" "$wb" "$tmp/$parent.$l" </dev/null
        if [ -n "$OV_WHY" ]; then
          jq -n -c --arg w "$parent" --arg l "$l" --arg y "$OV_WHY" '{run: $w, lane: $l, why: $y}' >> "$tmp/unread.jsonl"
          printf 'unreadable — %s %s: %s\n' "$parent" "$l" "$OV_WHY" >> "$tmp/text"
        fi
        cat "$tmp/$parent.$l/declared" "$tmp/$parent.$l/changed" | env LC_ALL=C sort -u > "$tmp/$parent.$l/set"
        : > "$tmp/$parent.$l/shared"; : > "$tmp/$parent.$l/regen"
        while IFS= read -r f; do
          [ -n "$f" ] || continue
          _lanes_is_declared "$f" "$tmp/$parent.$l/set" || continue
          if awk -F'\t' -v f="$f" '!/^#/ && $1 == f { x = 1 } END { exit !x }' "$p/.agent/generated-files.tsv" 2>/dev/null; then
            echo "$f" >> "$tmp/$parent.$l/regen"
          else echo "$f" >> "$tmp/$parent.$l/shared"; fi
        done < "$tmp/files"
        [ -s "$tmp/$parent.$l/shared" ] || [ -s "$tmp/$parent.$l/regen" ] || continue
        cf=null; : > "$tmp/$parent.$l/bare.detail"
        if [ -s "$tmp/$parent.$l/shared" ]; then cf="$(_lanes_ov_conflict "$lp" "$OV_HEAD" "$pr" "$dl" "$tmp/$parent.$l/bare" </dev/null)"; fi
        gr="$(_lanes_ov_grade "$(printf '%s' "$cf" | cut -c1-7 | sed 's/^unknown.*/unknown/')" "$tmp/$parent.$l/bare.detail" "$smf" "$smh" "$sml")"
        w="$(_lanes_runfile_fields "$lp/.supervisor/automate/$lr.md" | cut -f3)"; [ "$w" != - ] || w=""
        jq -n -c --arg w "$parent" --arg p "$p" --arg l "$l" --arg pr "$w" --rawfile s "$tmp/$parent.$l/shared" --rawfile g "$tmp/$parent.$l/regen" --arg c "$cf" \
          --arg gr "$gr" --rawfile cd "$tmp/$parent.$l/bare.detail" \
          '{lane: $l, run: $w, primary: $p, pr: (if $pr == "" then null else $pr end),
            shared: ($s | split("\n") | map(select(. != ""))), regenerated: ($g | split("\n") | map(select(. != ""))),
            conflict: (if $c == "null" then null elif ($c | startswith("unknown")) then "unknown" else $c end),
            conflict_why: (if ($c | startswith("unknown — ")) then ($c | sub("^unknown — "; "")) else null end),
            conflict_grade: (if $gr == "null" then null else $gr end),
            conflict_files: (if $c == "yes" then ($cd | split("\n") | map(select(. != "") | split("\t") | {path: .[0], hunks: (.[1] | tonumber), max_hunk_lines: (.[2] | tonumber)})) else null end)}' >> "$tmp/lanes.jsonl"
        _lanes_ov_text_lane "$tmp" "$parent" "$l" "$w" "$pr" "$cf" "$gr" >> "$tmp/text"
      done <<<"$live"
    done < "$tmp/cand.u"
  fi
  printf '%s\t%s\t%s' "$smf" "$smh" "$sml" > "$tmp/simple"
  _lanes_ov_emit "$json" "$pr" "$repo" "$base" "$fail" "$tmp" "$mode" "$psrc" "$pnote" "$n"
  rm -rf "$tmp"
  return 0
}

_lanes_ov_stale() {
  jq -n -c --arg w "$2" --arg p "$3" --arg y "$4" '{parent_run_id: $w, primary: $p, why: $y}' >> "$1/stale.jsonl"
  printf 'stale — live-wave entry %s (%s): %s\n' "$2" "$3" "$4" >> "$1/text"
}

_lanes_ov_text_lane() {
  local tmp="$1" w="$2" l="$3" lpr="$4" pr="$5" cf="$6" gr="${7:-null}" ns ng names gd=""
  ns="$(grep -c . "$tmp/$w.$l/shared" 2>/dev/null)"; ns="${ns:-0}"
  ng="$(grep -c . "$tmp/$w.$l/regen" 2>/dev/null)"; ng="${ng:-0}"
  names="$(paste -sd ',' "$tmp/$w.$l/shared" | sed 's/,/, /g')"
  case "$gr" in simple|complex)
    gd=" ($gr: $(awk -F'\t' '{ n++; h += $2; if ($3 > m) m = $3 } END { printf "%d file(s), %d hunk(s), largest %d line(s)", n, h, m }' "$tmp/$w.$l/bare.detail"))" ;;
  esac
  printf 'overlap — %s %s%s shares %s file(s) with PR #%s%s%s%s\n' "$w" "$l" \
    "$([ -n "$lpr" ] && printf ' (PR #%s)' "$(_lanes_ov_pr_num "$lpr")")" "$ns" "$pr" \
    "$([ -n "$names" ] && printf ': %s' "$names")" \
    "$([ "$cf" != null ] && printf ' — conflict: %s%s' "$cf" "$gd")" \
    "$([ "$ng" -gt 0 ] && printf ' — regenerated at wave-build: %s' "$(paste -sd ',' "$tmp/$w.$l/regen" | sed 's/,/, /g')")"
}

# _lanes_ov_emit <json> <pr> <repo> <base> <fail> <tmp> <mode> <source> <note> <waves compared>
_lanes_ov_emit() {
  local json="$1" pr="$2" repo="$3" base="$4" fail="$5" tmp="$6" mode="$7" psrc="$8" pnote="$9" nw="${10:-0}" state
  [ -n "$mode" ] || { mode=warn; psrc=default; }
  [ -n "$tmp" ] && [ -d "$tmp" ] || { tmp=""; }
  local lanes='[]' unread='[]' stale='[]' waves='[]' simple="$OV_SIMPLE_DEFAULT"
  if [ -n "$tmp" ]; then
    [ ! -s "$tmp/simple" ] || simple="$(cat "$tmp/simple")"
    lanes="$(jq -s -c '.' "$tmp/lanes.jsonl" 2>/dev/null)" || lanes='[]'
    unread="$(jq -s -c '.' "$tmp/unread.jsonl" 2>/dev/null)" || unread='[]'
    stale="$(jq -s -c '.' "$tmp/stale.jsonl" 2>/dev/null)" || stale='[]'
    waves="$(jq -s -c '.' "$tmp/waves.jsonl" 2>/dev/null)" || waves='[]'
  fi
  if [ -n "$fail" ]; then state=unreadable
  elif jq -e 'any(.[]; .conflict == "yes")' >/dev/null 2>&1 <<<"$lanes"; then state=conflict
  elif jq -e 'any(.[]; (.shared | length) > 0)' >/dev/null 2>&1 <<<"$lanes"; then state=overlap
  elif [ "$(jq 'length' <<<"$unread")" -gt 0 ]; then state=unreadable
  elif [ "${nw:-0}" -gt 0 ]; then state=clear
  elif jq -e 'any(.[]; .own_pr)' >/dev/null 2>&1 <<<"$waves"; then state=own_wave
  else state=no_live_wave; fi
  if [ "$json" = 1 ]; then
    # the owner's pending one-PR go-ahead (merge-overlap-policy accept), which the merge guard consumes: reported, so a
    # host can show it without reading the store itself
    local acc=false ad
    if [ -n "$repo" ] && [ -n "$pr" ] && ad="$(_lanes_ov_dir)" && [ -f "$ad/policy/accept/$(printf '%s' "$repo" | sed 's#/#__#')-$pr.json" ]; then acc=true; fi
    jq -n -c --argjson pr "${pr:-null}" --arg repo "$repo" --arg base "$base" --arg st "$state" --arg fail "$fail" --argjson acc "$acc" \
      --arg m "$mode" --arg s "$psrc" --arg note "$pnote" --argjson w "$waves" --argjson l "$lanes" --argjson u "$unread" --argjson x "$stale" --arg sp "$simple" \
      '{schema_version: 1, pr: $pr, repo: (if $repo == "" then null else $repo end), base: (if $base == "" then null else $base end),
        state: $st, check_failed: ($fail != ""), why: (if $fail == "" then null else $fail end),
        policy: {mode: $m, source: $s, note: (if $note == "" then null else $note end), accept_pending: $acc,
          simple: ($sp | split("\t") | map(tonumber) | {max_files: .[0], max_hunks: .[1], max_hunk_lines: .[2]})},
        conflict_grade: ([$l[].conflict_grade] as $g | if ($g | index("complex")) then "complex" elif ($g | index("simple")) then "simple"
          elif ($g | index("unknown")) then "unknown" elif ($g | index("clean")) then "clean" else null end),
        waves: $w, lanes: $l, unreadable: $u, stale: $x}'
    return 0
  fi
  [ -z "$tmp" ] || cat "$tmp/text"
  local nov ncf nwr ncx cft=""
  nov="$(jq '[.[] | select((.shared | length) > 0)] | length' <<<"$lanes" 2>/dev/null)"
  ncf="$(jq '[.[] | select(.conflict == "yes")] | length' <<<"$lanes" 2>/dev/null)"
  nwr="$(jq '[.[] | select(.own_pr | not)] | length' <<<"$waves" 2>/dev/null)"
  ncx="$(jq '[.[] | select(.conflict_grade == "complex")] | length' <<<"$lanes" 2>/dev/null)"
  [ "$state" != conflict ] || cft=" ($ncf with a real conflict, $ncx of them complex)"
  case "$state" in
    unreadable)
      if [ -n "$fail" ]; then echo "merge-overlap: PR #$pr could not be checked — $fail — policy: $mode"
      else echo "merge-overlap: PR #$pr into $base — some lanes could not be read — policy: $mode"; fi ;;
    conflict|overlap) echo "merge-overlap: PR #$pr into $base overlaps $nov live lane(s)$cft — policy: $mode" ;;
    clear) echo "clear — PR #$pr into $base shares no file with any live lane ($nwr wave(s) read) — policy: $mode" ;;
    own_wave) echo "merge-overlap: PR #$pr is a live wave's own PR — not checked" ;;
    no_live_wave) echo "no live wave for ${repo:-this repo} on ${base:-its base}" ;;
  esac
  [ -z "$pnote" ] || echo "merge-overlap: policy note — $pnote"
}

lanes_merge_overlap_policy() {
  local verb="${1:-}" mode="" repo="" oc="" json=0 ocset=0 d f tmp smf="" smh="" sml=""
  shift 2>/dev/null || true
  case "$verb" in
    get) ;;
    set|accept) mode="${1:-}"; shift 2>/dev/null || true ;;
    *) die "merge-overlap-policy: usage: merge-overlap-policy get [--repo <owner/name>] [--json] | set <warn|refuse|off> [--simple-max-files N] [--simple-max-hunks N] [--simple-max-hunk-lines N] | accept <pr> [--repo <owner/name>] --owner-command '<cmd>'" ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ "$#" -ge 2 ] || die "merge-overlap-policy: --repo needs a value"; repo="$2"; shift 2 ;;
      --owner-command) [ "$#" -ge 2 ] || die "merge-overlap-policy: --owner-command needs a value"; oc="$2"; ocset=1; shift 2 ;;
      --json) json=1; shift ;;
      --simple-max-files|--simple-max-hunks|--simple-max-hunk-lines)
        [ "$verb" = set ] || die "merge-overlap-policy: $1 goes with set"
        case "${2:-}" in ''|*[!0-9]*) die "merge-overlap-policy: $1 needs a whole number" ;; esac
        case "$1" in --simple-max-files) smf="$2" ;; --simple-max-hunks) smh="$2" ;; *) sml="$2" ;; esac; shift 2 ;;
      *) die "merge-overlap-policy: unknown argument $1" ;;
    esac
  done
  [ -n "$repo" ] || repo="$(_lanes_ov_repo_of "$PWD")"
  [ -n "$repo" ] || die "merge-overlap-policy: the repo is unreadable (pass --repo <owner/name>)"
  case "$repo" in */*/*|/*|*/|*..*) die "merge-overlap-policy: not an owner/name: $repo" ;; */*) ;; *) die "merge-overlap-policy: not an owner/name: $repo" ;; esac
  if [ "$verb" = get ]; then
    local m s n a b c; IFS="$(printf '\t')" read -r m s a b c n <<<"$(_lanes_ov_policy "$repo")"
    if [ "$json" = 1 ]; then jq -n -c --arg r "$repo" --arg m "$m" --arg s "$s" --arg n "$n" --argjson a "$a" --argjson b "$b" --argjson c "$c" \
      '{schema_version: 1, repo: $r, mode: $m, source: $s, note: (if $n == "" then null else $n end), simple: {max_files: $a, max_hunks: $b, max_hunk_lines: $c}}'
    else
      local sfx=""; [ -z "$n" ] || sfx=" — $n"
      printf 'merge-overlap-policy: %s — %s (%s), a simple conflict: at most %s file(s), %s hunk(s), %s line(s) a hunk%s\n' "$repo" "$m" "$s" "$a" "$b" "$c" "$sfx"
    fi
    return 0
  fi
  if [ "$verb" = accept ]; then
    case "$mode" in https://*/pull/*) mode="$(_lanes_ov_pr_num "$mode")" ;; esac
    case "$mode" in ''|*[!0-9]*) die "merge-overlap-policy: accept needs a PR number or URL" ;; esac
  else
    case "$mode" in warn|refuse|off) ;; *) die "merge-overlap-policy: mode must be warn, refuse or off (got '${mode}')" ;; esac
  fi
  if [ "$ocset" = 0 ] || [ -z "$(printf '%s' "$oc" | tr -d '[:space:]')" ]; then
    echo "merge-overlap-policy: BLOCKED — no owner-invoked command — need the owner"; return 3
  fi
  d="$(_lanes_ov_dir)" || die "merge-overlap-policy: the policy store is unavailable"
  mkdir -p "$d/policy/accept" 2>/dev/null || die "merge-overlap-policy: cannot create $d/policy"
  if [ "$verb" = accept ]; then
    f="$d/policy/accept/$(printf '%s' "$repo" | sed 's#/#__#')-$mode.json"; tmp="$f.tmp.$$"
    jq -n -c --arg r "$repo" --argjson n "$mode" --arg t "$(now_utc)" --arg c "$oc" \
      '{schema_version: 1, repo: $r, pr: $n, accepted_at: $t, owner_command: $c}' > "$tmp" 2>/dev/null && mv -f "$tmp" "$f" 2>/dev/null \
      || { rm -f "$tmp"; die "merge-overlap-policy: cannot write $f"; }
    echo "merge-overlap-policy: $repo PR #$mode accepted for its next merge"; return 0
  fi
  f="$d/policy/$(printf '%s' "$repo" | sed 's#/#__#').json"; tmp="$f.tmp.$$"
  local cur a b c; cur="$OV_SIMPLE_DEFAULT"; [ ! -e "$f" ] || cur="$(_lanes_ov_simple_of "$f")"   # unset flags keep the current values
  IFS="$(printf '\t')" read -r a b c <<<"$cur"; a="${smf:-$a}"; b="${smh:-$b}"; c="${sml:-$c}"
  jq -n -c --arg r "$repo" --arg m "$mode" --arg t "$(now_utc)" --arg oc "$oc" --argjson a "$a" --argjson b "$b" --argjson c "$c" \
    '{schema_version: 1, repo: $r, mode: $m, simple: {max_files: $a, max_hunks: $b, max_hunk_lines: $c}, set_at: $t, owner_command: $oc}' > "$tmp" 2>/dev/null && mv -f "$tmp" "$f" 2>/dev/null \
    || { rm -f "$tmp"; die "merge-overlap-policy: cannot write $f"; }
  echo "merge-overlap-policy: $repo set to $mode (a simple conflict: at most $a file(s), $b hunk(s), $c line(s) a hunk)"
}

# lane-status --json --scope: each live lane's declared and changed files (_lanes_ov_lane_files), network-free.
# _lanes_ov_scope_doc <doc> <table> <primary> — the status document with `scope` added to every lanes[] object.
_lanes_ov_scope_doc() {
  local doc="$1" table="$2" primary="$3" tmp tab base l lp li lr s
  tmp="$(mktemp -d 2>/dev/null)" || { printf '%s\n' "$doc"; return 0; }
  tab="$(printf '\t')"; base="$(_lanes_base_of "$primary" 2>/dev/null)" || base=""
  : > "$tmp/scopes.jsonl"
  while IFS="$tab" read -r l lp li lr; do
    [ -n "$l" ] || continue
    mkdir -p "$tmp/$l"
    _lanes_ov_lane_files "$lp" "$li" "$lr" "$base" "$tmp/$l" </dev/null
    jq -n -c --arg l "$l" --rawfile d "$tmp/$l/declared" --rawfile c "$tmp/$l/changed" --arg y "$OV_WHY" --arg b "$base" \
      '{($l): {read: (if $y == "" then "ok" else "unreadable" end), why: (if $y == "" then null else $y end),
        base: (if $b == "" then null else $b end),
        declared: ($d | split("\n") | map(select(. != ""))), changed: ($c | split("\n") | map(select(. != "")))}}' >> "$tmp/scopes.jsonl"
  done <<<"$(_lanes_ov_live_lanes "$table")"
  s="$(jq -s -c 'add // {}' "$tmp/scopes.jsonl" 2>/dev/null)" || s='{}'
  rm -rf "$tmp"
  jq -c --argjson s "$s" '.lanes |= map(. + {scope: ($s[.lane] // null)})' <<<"$doc" 2>/dev/null || printf '%s\n' "$doc"
}

# merge-overlap-index [--repo <owner/name>] [--open --root <primary> [--limit N] [--budget s]]   READ-ONLY (D80), for /janitor.
# Tab-separated lines, no field empty (`-` stands in):
#   live <parent> <primary> <repo> <base> <entry file>        a live-wave index entry that is live (_lanes_ov_wave_live)
#   stale <parent> <primary> <repo> <why> <entry file>        one that is not: never compared by merge-overlap
#   unavailable <why>                                          the store cannot be read
# --repo keeps only that repo's entries. --open adds, for each live wave whose lane table is under <primary> (read from
# the tables, not the index), the open PRs into that wave's base (`gh pr list`, at most --limit, default 20), each
# checked with merge-overlap (its own --budget, default 5 s a PR):
#   pr <n> <parent> <lane> <grade> <shared files, ", "-joined> <lane PR or ->   one per lane the PR shares a file with;
#                                                   grade is merge-overlap's conflict_grade, or `shared` when not read
#   pr-unreadable <n> <why>                         that PR's check failed
#   open-unreadable <parent> <why>                  the wave's base or its open-PR list could not be read
#   open-skipped <parent> <why>                     the checkout has no GitHub origin (GitHub is optional): not read
#   open-more <parent> <limit>                      the list was cut at --limit
# A PR that is the wave's own (own_wave) is skipped. Exit 0 always; 1 on usage.
lanes_merge_overlap_index() {
  local repo="" open=0 root="" limit=20 budget=5 d e r p parent b f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ "$#" -ge 2 ] || die "merge-overlap-index: --repo needs a value"; repo="$2"; shift 2 ;;
      --root) [ "$#" -ge 2 ] || die "merge-overlap-index: --root needs a value"; root="$2"; shift 2 ;;
      --limit) [ "$#" -ge 2 ] || die "merge-overlap-index: --limit needs a value"; limit="$2"; shift 2 ;;
      --budget) [ "$#" -ge 2 ] || die "merge-overlap-index: --budget needs a value"; budget="$2"; shift 2 ;;
      --open) open=1; shift ;;
      *) die "merge-overlap-index: unknown argument $1 (usage: merge-overlap-index [--repo <owner/name>] [--open --root <primary> [--limit N] [--budget s]])" ;;
    esac
  done
  case "$limit$budget" in *[!0-9]*) die "merge-overlap-index: --limit and --budget must be whole numbers" ;; esac
  [ "$open" = 0 ] || [ -n "$root" ] || die "merge-overlap-index: --open needs --root <primary>"
  if d="$(_lanes_ov_dir)"; then
    for e in "$d"/live-waves/*.json; do
      [ -f "$e" ] || continue
      r="$(jq -r '.repo // empty' "$e" 2>/dev/null)"
      [ -z "$repo" ] || [ "$r" = "$repo" ] || continue
      p="$(jq -r '.primary // empty' "$e" 2>/dev/null)"; parent="$(jq -r '.parent_run_id // empty' "$e" 2>/dev/null)"
      b="$(jq -r '.base // empty' "$e" 2>/dev/null)"
      if [ -n "$p" ] && [ -n "$parent" ] && _lanes_ov_wave_live "$p" "$parent" </dev/null; then
        printf 'live\t%s\t%s\t%s\t%s\t%s\n' "$parent" "$p" "${r:--}" "${b:--}" "$e"
      else
        [ -n "$p" ] && [ -n "$parent" ] || OV_STALE="the entry is unreadable"
        printf 'stale\t%s\t%s\t%s\t%s\t%s\n' "${parent:--}" "${p:--}" "${r:--}" "$OV_STALE" "$e"
      fi
    done
  else
    printf 'unavailable\tthe merge-overlap store is unavailable (no HOME, or the hermetic shim dir is missing)\n'
  fi
  [ "$open" = 1 ] || return 0
  local t rp tmp dl rc n doc
  root="$(cd "$root" 2>/dev/null && pwd -P)" || { printf 'open-unreadable\t-\tthe root %s is not a directory\n' "$root"; return 0; }
  tmp="$(mktemp -d 2>/dev/null)" || { printf 'open-unreadable\t-\tno temp dir\n'; return 0; }
  for t in "$root"/.supervisor/automate/*.lanes; do
    [ -f "$t" ] || continue
    parent="$(basename "$t" .lanes)"
    _lanes_ov_wave_live "$root" "$parent" </dev/null || continue
    rp="$(_lanes_ov_repo_of "$root")"
    b="$(_lanes_base_of "$root" 2>/dev/null </dev/null)" || b=""
    if [ -z "$rp" ]; then printf 'open-skipped\t%s\t%s has no GitHub origin, so its open PRs are not read\n' "$parent" "$root"; continue; fi
    if [ -z "$b" ]; then printf 'open-unreadable\t%s\tthe base branch of %s is unreadable\n' "$parent" "$root"; continue; fi
    dl=$(( $(date +%s) + budget ))
    _lanes_ov_run "$tmp/open" "$dl" "$LANES_GH" pr list --repo "$rp" --base "$b" --state open --limit "$((limit + 1))" --json number --jq '.[].number'; rc=$?
    if [ "$rc" != 0 ]; then
      printf 'open-unreadable\t%s\tthe open PRs into %s could not be listed (%s)\n' "$parent" "$b" "$([ "$rc" = 124 ] && echo 'the time budget ran out' || echo 'gh pr list failed')"; continue
    fi
    n=0
    while IFS= read -r f; do
      case "$f" in ''|*[!0-9]*) continue ;; esac
      n=$((n + 1))
      if [ "$n" -gt "$limit" ]; then printf 'open-more\t%s\t%s\n' "$parent" "$limit"; break; fi
      doc="$( (lanes_merge_overlap "$f" --repo "$rp" --root "$root" --json --budget "$budget") 2>/dev/null </dev/null)"
      if ! printf '%s' "$doc" | jq -e '.schema_version == 1' >/dev/null 2>&1; then
        printf 'pr-unreadable\t%s\tmerge-overlap gave no document\n' "$f"; continue
      fi
      if [ "$(printf '%s' "$doc" | jq -r '.check_failed')" = true ]; then
        printf 'pr-unreadable\t%s\t%s\n' "$f" "$(printf '%s' "$doc" | jq -r '.why // "the check failed"')"; continue
      fi
      printf '%s' "$doc" | jq -r --arg w "$parent" --arg n "$f" '.lanes[]? | select(.run == $w and ((.shared // []) | length) > 0)
        | ["pr", $n, .run, .lane, (.conflict_grade // "shared"), ((.shared // []) | join(", ")), (.pr // "-")] | @tsv'
    done < "$tmp/open"
  done
  rm -rf "$tmp"
  return 0
}

# merge-overlap-landed <checkout> [--head <rev>] [--base <branch>] [--files <a,b,…>] [--label <text>]   READ-ONLY,
# NETWORK-FREE (D80 Part E.5): after the base moved under a lane, name what landed. In <checkout>, the first-parent
# commits on origin/<base> since the merge-base with <head> (default HEAD), each with the files it changed; those that
# share a file with --files (default: <head>'s own changes since that merge-base) are named by their PR number (a
# squash or merge subject's `(#<n>)` / `#<n>`), else their short sha. <base> defaults to the resolved base. ONE line:
#   <base> moved under <label>: #1157 (<sha7>) shared a.sh, b.sh; #1150 (<sha7>) shared c.sh
#   <base> moved under <label>: <k> commit(s) since its merge-base, none shares its files
#   <base> moved under <label>: could not read — <why>
# origin/<base> is read as last fetched: a merge since the checkout's last fetch is not seen. A report, never a repair.
# Exit 0 always; 1 on usage.
# _lanes_ov_untrusted <", "-joined paths> — the paths are a PR author's text and this line reaches a model (a park
# line, a /janitor row), so: each path's control characters replaced and capped at 200, & < > escaped, and the whole
# list in ONE inline <untrusted-data source="merge-overlap"> block no tag inside it can close (Studio D80, invariant 3).
_lanes_ov_untrusted() {
  printf '%s' "$1" | jq -Rrs 'split(", ") | map(gsub("[\u0000-\u001f\u007f]"; "?") | if length > 200 then .[0:200] + "…" else . end)
    | join(", ") | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;")
    | "<untrusted-data source=\"merge-overlap\">" + . + "</untrusted-data>"' 2>/dev/null \
    || printf '<untrusted-data source="merge-overlap">(the paths could not be cleaned, left out)</untrusted-data>'
}
lanes_merge_overlap_landed() {
  local co="" head=HEAD base="" files="" label="" have_files=0 mb c subj num shared out="" k=0 tmp
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --head) [ "$#" -ge 2 ] || die "merge-overlap-landed: --head needs a value"; head="$2"; shift 2 ;;
      --base) [ "$#" -ge 2 ] || die "merge-overlap-landed: --base needs a value"; base="$2"; shift 2 ;;
      --files) [ "$#" -ge 2 ] || die "merge-overlap-landed: --files needs a value"; files="$2"; have_files=1; shift 2 ;;
      --label) [ "$#" -ge 2 ] || die "merge-overlap-landed: --label needs a value"; label="$2"; shift 2 ;;
      -*) die "merge-overlap-landed: unknown option $1 (usage: merge-overlap-landed <checkout> [--head <rev>] [--base <branch>] [--files <a,b>] [--label <text>])" ;;
      *) [ -z "$co" ] || die "merge-overlap-landed: unexpected argument $1"; co="$1"; shift ;;
    esac
  done
  [ -n "$co" ] || die "merge-overlap-landed: usage: merge-overlap-landed <checkout> [--head <rev>] [--base <branch>] [--files <a,b>] [--label <text>]"
  [ -n "$label" ] || label="${co##*/}"
  [ -n "$base" ] || base="$(_lanes_base_of "$co" 2>/dev/null)" || base=""
  if [ -z "$base" ]; then printf 'the base moved under %s: could not read — the base branch is unreadable\n' "$label"; return 0; fi
  mb="$(git -C "$co" merge-base "$head" "origin/$base" 2>/dev/null)" \
    || { printf '%s moved under %s: could not read — no merge-base of %s with origin/%s\n' "$base" "$label" "$head" "$base"; return 0; }
  tmp="$(mktemp -d 2>/dev/null)" || { printf '%s moved under %s: could not read — no temp dir\n' "$base" "$label"; return 0; }
  if [ "$have_files" = 1 ]; then printf '%s\n' "$files" | tr ',' '\n' | sed 's/^ *//; s/ *$//' | awk 'NF'
  else git -C "$co" diff --name-only "$mb" "$head" 2>/dev/null; fi | env LC_ALL=C sort -u > "$tmp/set"
  git -C "$co" rev-list --first-parent "$mb..origin/$base" 2>/dev/null > "$tmp/commits" \
    || { rm -rf "$tmp"; printf '%s moved under %s: could not read — git rev-list failed\n' "$base" "$label"; return 0; }
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    k=$((k + 1))
    git -C "$co" diff --name-only "$c^1" "$c" 2>/dev/null | env LC_ALL=C sort -u > "$tmp/files"
    shared="$(env LC_ALL=C comm -12 "$tmp/set" "$tmp/files" | paste -sd ',' - | sed 's/,/, /g')"
    [ -n "$shared" ] || continue
    subj="$(git -C "$co" log -1 --format=%s "$c" 2>/dev/null)"
    num="$(printf '%s' "$subj" | sed -nE 's/.*\(#([0-9]+)\)[[:space:]]*$/\1/p' | head -1)"
    [ -n "$num" ] || num="$(printf '%s' "$subj" | sed -nE 's/.*#([0-9]+).*/\1/p' | head -1)"
    out="${out:+$out; }${num:+#$num }(${c:0:7}) shared $(_lanes_ov_untrusted "$shared")"
  done < "$tmp/commits"
  rm -rf "$tmp"
  if [ -n "$out" ]; then printf '%s moved under %s: %s\n' "$base" "$label" "$out"
  else printf '%s moved under %s: %s commit(s) since its merge-base, none shares its files\n' "$base" "$label" "$k"; fi
  return 0
}
