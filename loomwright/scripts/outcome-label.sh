#!/usr/bin/env bash
# outcome-label.sh — the sharp post-merge outcome label: did a later commit undo or fix THIS PR's own work?
#
# ADVISORY / READ-ONLY / LOCAL. Reads local git only (no `gh`, no network), writes nothing outside its own
# mktemp scratch, never gates anything. It sits ALONGSIDE build-loop-evidence.sh's frozen file-level
# `durable` label and shares no code with it: the old label marks a PR "not durable" when any fix-style
# commit touches any FILE the PR touched, so one wide release commit marks many PRs at once. This label
# only counts a follow-up that reverts the PR's landing, names the PR, or rewrites a LINE the PR wrote.
#
# USAGE (CLI)
#   outcome-label.sh [--root <repo>] [--base <ref>] [--window-days D] [--now <epoch>] [--merge-sha <sha>]
#                    [--summary] <pr-number>...
#     --root <repo>      repository to read (default: the current directory)
#     --base <ref>       the history PRs landed on; its FIRST-PARENT line is where landings are looked up
#                        (default: HEAD — the checked-out history, the same one build-loop-evidence.sh reads)
#     --window-days D    days after landing a follow-up can count (default 14; a positive integer)
#     --now <epoch>      "as of" time (default: the current time). Only commits up to --now are read, so a
#                        fixed --now gives a reproducible label
#     --merge-sha <sha>  the landing commit, given instead of looked up (only with exactly one PR; an empty
#                        value means "not given", so the landing is looked up by number)
#     --summary          print ONE summary object instead of the per-PR lines (see SUMMARY below)
#   Numbers are digit-capped (PR and --now at most 12 digits, --window-days at most 5) so no value can wrap
#   bash arithmetic; an empty --root is a usage error (git would read it as the current directory).
#   git runs with an inherited GIT_DIR / GIT_WORK_TREE unset, `log.showSignature` off and any configured
#   blame ignore-revs list cleared, so the caller's environment and git config cannot change a label.
#   Output: one JSON line per PR, in argument order:
#     {pr, landing_sha, merged_at, window_end, label, by, evidence_sha, reason}
#   `merged_at` / `window_end` are UTC ISO-8601 strings; `by` is set only for follow_up_fix, `evidence_sha`
#   (the full sha of the deciding commit) only for reverted / follow_up_fix, `reason` only for unknown.
#   Exit: 0, also when a PR is unknown. 2 on a usage error (bad flag or value; nothing is printed on stdout).
#   jq missing: one stderr line, nothing on stdout, exit 0.
#
# LABELS (closed list, this precedence; window = landing committer time + D days, read up to --now):
#   reverted       a commit in the window whose body says `This reverts commit <hex>` where <hex> (7+ hex
#                  digits) is a prefix of the landing sha, or whose subject reverts the landing's own subject:
#                  `Revert "<s>"` (optionally followed by the revert's own ` (#M)`) or an unquoted
#                  `Revert <s>` / `revert: <s>`, where <s> itself claims #N as a landing does (see below). A
#                  `#N` anywhere else in a revert subject does not count, and a revert of any other commit (an
#                  in-branch version bump, or another PR whose subject merely mentions #N) is not one.
#   follow_up_fix  a commit in the window whose subject matches the ignore file's `fix_subject_ere` AND either
#                  names `#N` (by: names_pr — never for a subject starting `Revert`/`revert`, which names a PR
#                  only through the reverted landing subject above; a revert of PR M whose subject mentions
#                  #N is no fix of N) or modifies/deletes a line the PR introduced, in a file not on
#                  the ignore list (by: line_overlap). "Introduced" = `git blame` at the follow-up's first
#                  parent, bounded at the landing's first parent, attributes the line to the squash landing
#                  or to a commit of the true merge's branch. Pure insertions never count; renames after
#                  landing are followed. A merge commit is never line-checked (its branch commits are).
#   stayed         none of the above and the window has closed (--now is past window_end).
#   pending        none of the above and the window is still open. reverted / follow_up_fix are final at once.
#   unknown        the history is ambiguous or unreadable; never guessed into another label. `reason`:
#                    git_unavailable         git missing, --root is not a git repository, no temp dir could
#                                            be made, or a read while labelling (git rev-list / diff / log,
#                                            or the awk pass over its output) failed partway
#                    ignore_list_unreadable  the ignore file is missing, empty, malformed, or a key is not a
#                                            non-empty array / string (never read as "nothing is hot")
#                    shallow_history         --root is a shallow clone
#                    base_unresolved         --base does not name a commit
#                    landing_not_found       no first-parent commit claims the PR
#                    ambiguous_landing       more than one first-parent commit claims #N and no --merge-sha
#                    landing_not_on_base     --merge-sha is not a commit on --base's first-parent history
#                    landing_unclaimed       --merge-sha is a non-merge commit whose subject does not claim #N
#                                            (a rebase merge: the PR's earlier commits cannot be attributed, so
#                                            the label would be a guess). A squash landing claims #N; a true
#                                            merge brings its whole branch and is never refused here
#                    blame_failed            a needed git diff/blame failed and nothing stronger was found
#   `#N` is matched as a whole number (`#7` never matches `#70`). A landing is a first-parent commit whose
#   subject ends `(#N)` or starts `Merge pull request #N `. These labels and reasons are the eval's label
#   vocabulary; the result contract that records them is docs/result-schemas/replay-eval-result.md.
#
# IGNORE LIST (data, not code): ${LOOMWRIGHT_OUTCOME_LABEL_IGNORE:-<plugin root>/docs/outcome-label-ignore.json},
#   keys `basenames` (matched against a path's last component), `path_prefixes` (matched against the start
#   of a repo-relative path) and `fix_subject_ere` (the fix-style subject pattern). The env var is the
#   documented override (tests point it at a copy). Each key must be a non-empty array of non-empty strings
#   / a non-empty valid ERE string, or every PR is unknown/ignore_list_unreadable.
#
# SUMMARY (--summary): one JSON object — `total`; `labels` (a count for each of the five labels);
#   `unknown_reasons` and `by` (counts); `bad_rate` ("x/y": reverted+follow_up_fix over those plus stayed,
#   "n/a" when that is 0); `evidence` (one {sha, count, prs} per deciding commit, most PRs first) and
#   `clusters` (the evidence entries that decide more than one PR — a hot commit shows up here).
#
# LIBRARY INTERFACE (source this file; nothing runs and no shell option changes on source):
#   ol_ignore_path               print the ignore-file path in effect (honours the override)
#   ol_load_ignore [<path>]      read the ignore file; sets OL_IGNORE_OK (1 readable / 0 not), OL_IGNORE_FILE,
#                                OL_FIX_ERE. ol_label_pr calls it on first use when the caller has not
#   ol_ignore_hash               print `git hash-object` of the loaded ignore file ("" when unreadable)
#   ol_label_pr <root> <base> <window_days> <now_epoch> <pr> [<merge_sha>]
#                                print ONE JSON line (the shape above) for one PR; returns 0, or 1 with no
#                                output when jq is missing. Arguments are not re-validated: pass a numeric
#                                pr / window_days / now_epoch (the CLI validates them)
#   ol_summarize                 read per-PR JSON lines on stdin, print the SUMMARY object
#   ol_main "$@"                 the CLI
#   Every name this file defines starts with ol_ / _ol_ / OL_ / _OL_.
#
# PORTABILITY: bash 3.2 + BSD/GNU userland. No mapfile, no associative arrays, no timeout/stat/sed -i, no
# pipefail-sensitive `grep -q`; paths are read NUL-separated (`--raw -z`) and pathspecs are literal, so a
# path holding a newline, quote or glob character is handled; JSON is built only with jq --arg/--argjson.

_OL_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_OL_US=$'\037'

ol_ignore_path() {
  printf '%s\n' "${LOOMWRIGHT_OUTCOME_LABEL_IGNORE:-$_OL_HERE/../docs/outcome-label-ignore.json}"
}

ol_load_ignore() {
  local f="${1:-}"
  [ -n "$f" ] || f="$(ol_ignore_path)"
  OL_IGNORE_LOADED=1; OL_IGNORE_OK=0; OL_IGNORE_FILE="$f"; OL_FIX_ERE=""
  _OL_BASENAMES=""; _OL_PREFIXES=""
  command -v jq >/dev/null 2>&1 || return 0
  [ -s "$f" ] || return 0
  jq -e 'type == "object"
    and ([.basenames, .path_prefixes] | all(type == "array" and length > 0
          and all(.[]; type == "string" and length > 0)))
    and (.fix_subject_ere | type == "string" and length > 0)' "$f" >/dev/null 2>&1 || return 0
  local ere bn px rc
  ere="$(jq -r '.fix_subject_ere' "$f" 2>/dev/null)" || return 0
  bn="$(jq -r '.basenames | join("\u001f")' "$f" 2>/dev/null)" || return 0
  px="$(jq -r '.path_prefixes | join("\u001f")' "$f" 2>/dev/null)" || return 0
  grep -E -- "$ere" >/dev/null 2>&1 <<<"x"; rc=$?
  [ "$rc" -le 1 ] || return 0   # 2 = the pattern does not compile
  OL_FIX_ERE="$ere"
  _OL_BASENAMES="$_OL_US$bn$_OL_US"
  _OL_PREFIXES="$px"
  OL_IGNORE_OK=1
  return 0
}

ol_ignore_hash() {
  [ "${OL_IGNORE_OK:-0}" = 1 ] || { printf '\n'; return 0; }
  git hash-object -- "$OL_IGNORE_FILE" 2>/dev/null || printf '\n'
}

# _ol_ignored <path> — 0 when the path is on the ignore list (basename or path prefix)
_ol_ignored() {
  local p="$1" b="${1##*/}" x rest
  case "$_OL_BASENAMES" in *"$_OL_US$b$_OL_US"*) return 0 ;; esac
  rest="$_OL_PREFIXES"
  while [ -n "$rest" ]; do
    x="${rest%%"$_OL_US"*}"
    case "$rest" in *"$_OL_US"*) rest="${rest#*"$_OL_US"}" ;; *) rest="" ;; esac
    case "$p" in "$x"*) return 0 ;; esac
  done
  return 1
}

# _ol_in <set> <item> — 0 when item is in a $_OL_US-delimited set string
_ol_in() { case "$1" in *"$_OL_US$2$_OL_US"*) return 0 ;; esac; return 1; }

# _ol_git — git in --root, isolated from an inherited GIT_DIR / GIT_WORK_TREE (which would override -C) and
# from user config that changes what is parsed (a signature block inside `log --format` output). Each blame
# call also clears any configured ignore-revs list (`--ignore-revs-file ""`), which would move attribution
# away from the commit that wrote a line; `-c blame.ignoreRevsFile=` does NOT clear it.
_ol_git() {
  ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
    exec git --literal-pathspecs -c log.showSignature=false -C "$_OL_ROOT" "$@" )
}

# _ol_blame_own <fix_sha> <old_path> <new_path|""> — 0 when a line the fix modifies or deletes was written
# by one of the PR's own commits; 1 when none was; 2 when the diff or the blame failed.
_ol_blame_own() {
  local c="$1" old="$2" new="$3" hunks s n line sha
  if [ -n "$new" ] && [ "$new" != "$old" ]; then
    hunks="$(_ol_git diff -U0 --no-color --no-ext-diff -M "$c^" "$c" -- "$old" "$new" 2>/dev/null)" || return 2
  else
    hunks="$(_ol_git diff -U0 --no-color --no-ext-diff "$c^" "$c" -- "$old" 2>/dev/null)" || return 2
  fi
  # old-side ranges of each hunk; a count of 0 is a pure insertion and is skipped
  hunks="$(printf '%s\n' "$hunks" | awk '/^@@ -/ {
      r = $2; sub(/^-/, "", r); n = split(r, a, ",");
      cnt = (n > 1) ? a[2] : 1;
      if (cnt + 0 > 0) print a[1] " " cnt
    }')"
  [ -n "$hunks" ] || return 1
  while read -r s n; do
    [ -n "$s" ] || continue
    if [ -n "$_OL_BOUND" ]; then
      line="$(_ol_git blame --porcelain --ignore-revs-file "" -L "$s,+$n" "$_OL_BOUND..$c^" -- "$old" 2>/dev/null </dev/null)" || return 2
    else
      line="$(_ol_git blame --porcelain --ignore-revs-file "" -L "$s,+$n" "$c^" -- "$old" 2>/dev/null </dev/null)" || return 2
    fi
    while read -r sha _; do
      _ol_in "$_OL_OWN" "$sha" && return 0
    done <<EOF
$(printf '%s\n' "$line" | grep -E '^[0-9a-f]{40,64} [0-9]+ [0-9]+')
EOF
  done <<EOF
$hunks
EOF
  return 1
}

# _ol_claims <subject> <pr> — 0 when the subject claims #pr as a landing does: it ends `(#pr)` or starts
# `Merge pull request #pr ` (the same two shapes the first-parent claim lookup in _ol_label_in reads)
_ol_claims() {
  local _ol_sq="\\(#$2\\)\$" _ol_mg="^Merge pull request #$2( |\$)"
  [[ $1 =~ $_ol_sq ]] || [[ $1 =~ $_ol_mg ]]
}

# _ol_reverts_subject <subject> <pr> — 0 when a revert subject names the reverted commit's own subject and that
# subject claims #pr: `Revert "<s>"` (optionally followed by the revert's own ` (#M)`), else an unquoted
# `Revert <s>` / `revert: <s>`. A #pr anywhere else in the subject is not a revert of the landing.
_ol_reverts_subject() {
  local _ol_q='^[Rr]evert "(.*)"( \(#[0-9]+\))?$' _ol_u='^[Rr]evert:? +([^"].*)$'
  if [[ $1 =~ $_ol_q ]]; then _ol_claims "${BASH_REMATCH[1]}" "$2"; return; fi
  if [[ $1 =~ $_ol_u ]]; then _ol_claims "${BASH_REMATCH[1]}" "$2"; return; fi
  return 1
}

# _ol_scan <tmpdir> <pr> — read the window's candidates oldest first; sets _OL_REV, _OL_FIX, _OL_FIXBY,
# _OL_BLAMEFAIL. Returns 1 when git failed (the caller labels unknown/git_unavailable).
_ol_scan() {
  local t="$1" pr="$2" sha ct parents subj tok need st old new cur hits tk rc skip
  local _ol_names_re
  _ol_names_re="#${pr}([^0-9]|\$)"
  _OL_REV=""; _OL_FIX=""; _OL_FIXBY=""; _OL_BLAMEFAIL=0
  [ -s "$t/cand.tsv" ] || return 0
  # bodies that say `This reverts commit <hex>` naming this landing
  _ol_git log --format='%H' --grep='This reverts commit ' "$_OL_LANDING..$_OL_BASE_SHA" >"$t/revgrep" 2>/dev/null || return 1
  local revbody="$_OL_US"
  while read -r sha; do
    [ -n "$sha" ] || continue
    hits="$(_ol_git log -1 --format='%B' "$sha" 2>/dev/null | grep -oE 'This reverts commit [0-9a-fA-F]{7,64}')"
    while read -r _ _ _ tk; do
      [ -n "$tk" ] || continue
      tk="$(printf '%s' "$tk" | tr 'A-F' 'a-f')"
      case "$_OL_LANDING" in "$tk"*) revbody="$revbody$sha$_OL_US"; break ;; esac
    done <<EOF
$hits
EOF
  done <"$t/revgrep"
  # pass 1: revert and fix-subject rules; collect the fix-style non-merge commits that need a line check
  local linecheck="$_OL_US"
  while IFS=$'\t' read -r sha ct parents subj; do
    [ -n "$sha" ] || continue
    if [ -z "$_OL_REV" ]; then
      if _ol_in "$revbody" "$sha"; then
        _OL_REV="$sha"
      elif _ol_reverts_subject "$subj" "$pr"; then
        _OL_REV="$sha"
      fi
    fi
    if [ -z "$_OL_FIX" ] && [[ $subj =~ $OL_FIX_ERE ]]; then
      if ! [[ $subj =~ ^[Rr]evert ]] && [[ $subj =~ $_ol_names_re ]]; then
        _OL_FIX="$sha"; _OL_FIXBY="names_pr"
      else
        case "$parents" in *" "*) : ;; *) linecheck="$linecheck$sha$_OL_US" ;; esac
      fi
    fi
  done <"$t/cand.tsv"
  # pass 2: every candidate's file changes oldest first — follow renames of the PR's paths, and line-check
  # the fix-style commits. A names_pr fix is already decided, so it needs no line check.
  [ -n "$_OL_FIX" ] && return 0
  [ "$linecheck" = "$_OL_US" ] && return 0
  cut -f1 "$t/cand.tsv" | _ol_git log --no-walk=unsorted --stdin --format='%x01%H' --raw -z -M >"$t/raw" 2>/dev/null || return 1
  need=0; cur=""; st=""; old=""; new=""; skip=0
  while IFS= read -r -d '' tok; do
    if [ "$need" -eq 0 ]; then
      tok="${tok#$'\n'}"
      case "$tok" in
        $'\001'*) cur="${tok#$'\001'}" ;;
        :*) st="${tok##* }"; st="${st%%[0-9]*}"; old=""; new=""
            case "$st" in R|C) need=2 ;; *) need=1 ;; esac ;;
      esac
      continue
    fi
    if [ -z "$old" ]; then old="$tok"; else new="$tok"; fi
    need=$((need - 1))
    [ "$need" -eq 0 ] || continue
    # one file record complete: (st, old, new). Only a path the PR changed (or a rename of one) counts.
    if [ "$st" != "A" ] && _ol_in "$_OL_PRSET" "$old"; then
      if _ol_in "$linecheck" "$cur"; then
        skip=0
        _ol_ignored "$old" && skip=1
        if [ "$skip" -eq 0 ]; then
          _ol_blame_own "$cur" "$old" "$new"; rc=$?
          if [ "$rc" -eq 0 ]; then _OL_FIX="$cur"; _OL_FIXBY="line_overlap"; return 0; fi
          [ "$rc" -eq 2 ] && _OL_BLAMEFAIL=1
        fi
      fi
      [ "$st" = "R" ] && [ -n "$new" ] && _OL_PRSET="$_OL_PRSET$new$_OL_US"
    fi
  done <"$t/raw"
  return 0
}

# _ol_label <root> <base> <days> <now> <pr> [<merge_sha>] — sets _OL_LANDING _OL_LCT _OL_WEND _OL_LABEL
# _OL_BY _OL_EV _OL_REASON
_ol_label() {
  local base="$2" days="$3" now="$4" pr="$5" msha="${6:-}" t n hi p1 rc
  _OL_ROOT="$1"; _OL_LANDING=""; _OL_LCT=""; _OL_WEND=""; _OL_LABEL="unknown"; _OL_BY=""; _OL_EV=""; _OL_REASON=""
  command -v git >/dev/null 2>&1 || { _OL_REASON="git_unavailable"; return 0; }
  _ol_git rev-parse --git-dir >/dev/null 2>&1 || { _OL_REASON="git_unavailable"; return 0; }
  [ "${OL_IGNORE_OK:-0}" = 1 ] || { _OL_REASON="ignore_list_unreadable"; return 0; }
  if [ "$(_ol_git rev-parse --is-shallow-repository 2>/dev/null)" = "true" ]; then
    _OL_REASON="shallow_history"; return 0
  fi
  _OL_BASE_SHA="$(_ol_git rev-parse --verify -q "$base^{commit}" 2>/dev/null)" || { _OL_REASON="base_unresolved"; return 0; }
  t="$(mktemp -d 2>/dev/null)" || { _OL_REASON="git_unavailable"; return 0; }
  _ol_label_in "$t" "$days" "$now" "$pr" "$msha"; rc=$?
  rm -rf "$t" 2>/dev/null
  if [ "$rc" -ne 0 ]; then
    _OL_LABEL="unknown"; _OL_BY=""; _OL_EV=""; _OL_REASON="git_unavailable"
  fi
  return 0
}

# _ol_label_in <tmpdir> <days> <now> <pr> <merge_sha> — the body of _ol_label; returns 1 when git failed
_ol_label_in() {
  local t="$1" days="$2" now="$3" pr="$4" msha="$5" n hi p1 _ol_k
  _ol_git log --first-parent --format='%H%x09%s' "$_OL_BASE_SHA" >"$t/fp.tsv" 2>/dev/null || return 1
  if [ -n "$msha" ]; then
    _OL_LANDING="$(_ol_git rev-parse --verify -q "$msha^{commit}" 2>/dev/null)" || _OL_LANDING=""
    if [ -z "$_OL_LANDING" ] || ! cut -f1 "$t/fp.tsv" | grep -Fx -- "$_OL_LANDING" >/dev/null 2>&1; then
      _OL_LANDING=""; _OL_REASON="landing_not_on_base"; return 0
    fi
    # a non-merge landing must claim #N (a squash does); otherwise it is a rebase merge's last commit, and the
    # PR's earlier commits cannot be told apart from the base's — unknown, never a guess
    _ol_k="$(_ol_git log -1 --format='%P' "$_OL_LANDING" 2>/dev/null)" || return 1
    case "$_ol_k" in
      *" "*) : ;;
      *) _ol_k="$(_ol_git log -1 --format='%s' "$_OL_LANDING" 2>/dev/null)" || return 1
         _ol_claims "$_ol_k" "$pr" || { _OL_LANDING=""; _OL_REASON="landing_unclaimed"; return 0; } ;;
    esac
  else
    awk -F'\t' -v n="$pr" '{
        s = substr($0, index($0, "\t") + 1)
        if (s ~ ("\\(#" n "\\)$") || s ~ ("^Merge pull request #" n "( |$)")) print $1
      }' "$t/fp.tsv" >"$t/claims" 2>/dev/null || return 1
    n="$(grep -c . "$t/claims" 2>/dev/null)"
    case "$n" in
      0|"") _OL_REASON="landing_not_found"; return 0 ;;
      1) _OL_LANDING="$(head -n 1 "$t/claims")" ;;
      *) _OL_REASON="ambiguous_landing"; return 0 ;;
    esac
  fi
  _OL_LCT="$(_ol_git log -1 --format='%ct' "$_OL_LANDING" 2>/dev/null)" || return 1
  case "$_OL_LCT" in ''|*[!0-9]*) return 1 ;; esac
  _OL_WEND=$((_OL_LCT + days * 86400))
  hi="$_OL_WEND"; [ "$now" -lt "$hi" ] && hi="$now"
  # the PR's own commits: the landing plus, for a true merge, its branch (everything the landing brings in
  # that its first parent did not have). Blame is bounded at the first parent.
  p1="$(_ol_git rev-parse --verify -q "$_OL_LANDING^1" 2>/dev/null)" || p1=""
  _OL_BOUND="$p1"
  if [ -n "$p1" ]; then
    _ol_git rev-list "$_OL_LANDING" "^$p1" >"$t/own" 2>/dev/null || return 1
    _ol_git diff --raw -z -M "$p1" "$_OL_LANDING" >"$t/prraw" 2>/dev/null || return 1
  else
    printf '%s\n' "$_OL_LANDING" >"$t/own"
    _ol_git diff-tree --root --raw -z -r -M "$_OL_LANDING" >"$t/prraw" 2>/dev/null || return 1
  fi
  _OL_OWN="$_OL_US$(tr '\n' "$_OL_US" <"$t/own")"
  # the PR's paths at landing (the new side of each changed file)
  _OL_PRSET="$_OL_US"
  local tok need=0 st="" last=""
  while IFS= read -r -d '' tok; do
    if [ "$need" -eq 0 ]; then
      tok="${tok#$'\n'}"
      case "$tok" in :*) st="${tok##* }"; st="${st%%[0-9]*}"; case "$st" in R|C) need=2 ;; *) need=1 ;; esac ;; esac
      continue
    fi
    last="$tok"; need=$((need - 1))
    [ "$need" -eq 0 ] && [ "$st" != "D" ] && _OL_PRSET="$_OL_PRSET$last$_OL_US"
  done <"$t/prraw"
  # candidates: commits on the base after the landing (so never the PR's own), committed in (landing, hi]
  _ol_git log --reverse --format='%H%x09%ct%x09%P%x09%s' "$_OL_LANDING..$_OL_BASE_SHA" >"$t/all.tsv" 2>/dev/null || return 1
  awk -F'\t' -v lo="$_OL_LCT" -v hi="$hi" '($2 ~ /^[0-9]+$/) && ($2 + 0 > lo + 0) && ($2 + 0 <= hi + 0)' \
    "$t/all.tsv" >"$t/cand.tsv" 2>/dev/null || return 1
  _ol_scan "$t" "$pr" || return 1
  # precedence: reverted, then follow_up_fix
  _OL_LABEL=""
  for _ol_k in reverted follow_up_fix; do
    case "$_ol_k" in
      reverted) if [ -n "$_OL_REV" ]; then _OL_LABEL="reverted"; _OL_EV="$_OL_REV"; break; fi ;;
      follow_up_fix) if [ -n "$_OL_FIX" ]; then _OL_LABEL="follow_up_fix"; _OL_BY="$_OL_FIXBY"; _OL_EV="$_OL_FIX"; break; fi ;;
    esac
  done
  if [ -z "$_OL_LABEL" ]; then
    if [ "$_OL_BLAMEFAIL" -eq 1 ]; then _OL_LABEL="unknown"; _OL_REASON="blame_failed"
    elif [ "$now" -lt "$_OL_WEND" ]; then _OL_LABEL="pending"
    else _OL_LABEL="stayed"
    fi
  fi
  return 0
}

ol_label_pr() {
  command -v jq >/dev/null 2>&1 || return 1
  [ "${OL_IGNORE_LOADED:-0}" = 1 ] || ol_load_ignore
  _ol_label "$@"
  jq -cn --argjson pr "$5" --arg l "$_OL_LANDING" --arg ct "$_OL_LCT" --arg we "$_OL_WEND" \
    --arg label "$_OL_LABEL" --arg by "$_OL_BY" --arg ev "$_OL_EV" --arg reason "$_OL_REASON" '
    def nul: if . == "" then null else . end;
    def iso: if . == "" then null else (tonumber | todate) end;
    {pr: $pr, landing_sha: ($l | nul), merged_at: ($ct | iso), window_end: ($we | iso),
     label: $label, by: ($by | nul), evidence_sha: ($ev | nul), reason: ($reason | nul)}'
  return 0
}

ol_summarize() {
  jq -cs '
    {total: length,
     labels: (reduce .[] as $r ({reverted: 0, follow_up_fix: 0, stayed: 0, pending: 0, unknown: 0};
              .[$r.label] += 1)),
     unknown_reasons: (reduce (.[] | select(.label == "unknown") | .reason // "none") as $x ({}; .[$x] += 1)),
     by: (reduce (.[] | select(.by != null) | .by) as $x ({}; .[$x] += 1)),
     bad_rate: ((map(select(.label == "reverted" or .label == "follow_up_fix")) | length) as $b
                | (map(select(.label == "stayed")) | length) as $s
                | if ($b + $s) == 0 then "n/a" else "\($b)/\($b + $s)" end),
     evidence: ([.[] | select(.evidence_sha != null)] | group_by(.evidence_sha)
                | map({sha: .[0].evidence_sha, count: length, prs: map(.pr)})
                | sort_by(-.count, .sha))}
    | .clusters = [.evidence[] | select(.count > 1)]'
}

_ol_usage() {
  cat <<'EOF'
usage: outcome-label.sh [--root <repo>] [--base <ref>] [--window-days D] [--now <epoch>]
                        [--merge-sha <sha>] [--summary] <pr-number>...
One JSON line per PR: {pr, landing_sha, merged_at, window_end, label, by, evidence_sha, reason}.
Labels: reverted | follow_up_fix | stayed | pending | unknown. Local git only. See the header.
EOF
}

ol_main() {
  local root="." base="HEAD" days=14 now="" msha="" summary=0 prs="" p count=0 out
  while [ $# -gt 0 ]; do
    case "$1" in
      --root|--base|--window-days|--now|--merge-sha)
        [ $# -ge 2 ] || { echo "outcome-label: $1 needs a value" >&2; _ol_usage >&2; return 2; }
        case "$1" in
          --root) root="$2" ;; --base) base="$2" ;; --window-days) days="$2" ;;
          --now) now="$2" ;; --merge-sha) msha="$2" ;;
        esac
        shift 2 ;;
      --summary) summary=1; shift ;;
      -h|--help) _ol_usage; return 0 ;;
      --) shift; break ;;
      -*) echo "outcome-label: unknown flag $1" >&2; _ol_usage >&2; return 2 ;;
      *) prs="$prs $1"; shift ;;
    esac
  done
  while [ $# -gt 0 ]; do prs="$prs $1"; shift; done
  [ -n "$root" ] || { echo "outcome-label: --root must not be empty" >&2; return 2; }
  # digit-count caps keep every value inside bash's 64-bit arithmetic (an over-long number would wrap)
  case "$days" in ''|*[!0-9]*) days="" ;; esac
  if [ -z "$days" ] || [ "${#days}" -gt 5 ] || [ "$((10#$days))" -eq 0 ]; then
    echo "outcome-label: --window-days must be a positive integer (at most 5 digits)" >&2; return 2
  fi
  [ -n "$now" ] || now="$(date +%s)"
  case "$now" in ''|*[!0-9]*) now="" ;; esac
  if [ -z "$now" ] || [ "${#now}" -gt 12 ]; then
    echo "outcome-label: --now must be an epoch in whole seconds (at most 12 digits)" >&2; return 2
  fi
  for p in $prs; do
    case "$p" in *[!0-9]*) echo "outcome-label: not a PR number: $p" >&2; return 2 ;; esac
    [ "${#p}" -le 12 ] || { echo "outcome-label: PR number too long: $p" >&2; return 2; }
    count=$((count + 1))
  done
  [ "$count" -gt 0 ] || { echo "outcome-label: no PR number given" >&2; _ol_usage >&2; return 2; }
  if [ -n "$msha" ] && [ "$count" -ne 1 ]; then
    echo "outcome-label: --merge-sha needs exactly one PR number" >&2; return 2
  fi
  command -v jq >/dev/null 2>&1 || { echo "outcome-label: jq not found on PATH — no labels" >&2; return 0; }
  days=$((10#$days)); now=$((10#$now))
  ol_load_ignore
  out=""
  for p in $prs; do
    out="$out$(ol_label_pr "$root" "$base" "$days" "$now" "$((10#$p))" "$msha")
"
  done
  if [ "$summary" -eq 1 ]; then
    printf '%s' "$out" | ol_summarize
  else
    printf '%s' "$out"
  fi
  return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  ol_main "$@"
  exit $?
fi
