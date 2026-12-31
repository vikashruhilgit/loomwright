# config-integrity.d/instructions.sh — the `instruction` leg of config-integrity.sh: the instruction files
# an unattended run obeys (user scope, each loaded plugin root, the project), compared line by line with
# the baseline the owner approved, plus the owner's `diff`. Sourced by config-integrity.sh (listed by name
# there, never globbed); needs sources.sh and the plugin leg's loaded roots. Defines functions only and
# runs nothing at source time. What is covered, the item reasons and the honest limits are
# config-integrity.sh's header (§INSTRUCTIONS); the baseline's shape is docs/result-schemas/config-integrity.md.
#
# THE RULE THIS FILE KEEPS: a drifted line is untrusted text. Only `_ci_instr_show 1` prints one, and only
# `diff` outside a session and `approve` in the owner's terminal call it. Everything `check` returns is a
# path token, a scope token or a count.
#
# Scratch files (CI_INSTR_T, one temp dir per collect, removed by ci_instr_cleanup; tab-separated):
#   rows  S <scope> <install_path|->                             a scope this run loads
#         R <i> <scope> <rel> <ok|u> <f|l|-> <r|-> <src|->       one covered file (r = report-only; src =
#                                                                the bytes to hash: the file, or a scratch
#                                                                file holding a symlink's target string)
#         H <i> <sha256>                                         the hash of an `ok` row
#         V <i> <g|u>                                            via_git, or listed by the base but unreadable there
#   cmp   <verb> <scope> <name> <baseline sha|-> <type> <r|-> <src|-> <raw rel> <first|-> <via|->
#         verb: same | new | changed | removed | unreadable; names are printable tokens, `raw rel` is not;
#         `first` = the baseline holds no such scope yet
#   find  cmp with verbs settled (`noblob` = the approved copy is gone) + <lines added> <lines removed>
#         + the original verb
#   findg find with the many files of one dependency folder as one `deps` row (_ci_instr_group)
#
# Bash 3.2 / BSD-safe: no namerefs, mapfile, associative arrays or GNU-only flags.

CI_INSTR_T=""; CI_INSTR_N=0; CI_INSTR_BAD=""; CI_INSTR_ADV=""
CI_INSTR_ST=not_checked; CI_INSTR_VIA=0; CI_INSTR_PLAN=""
CI_INSTR_RS=""; CI_INSTR_CS=""  # this run's tracked-file and this-checkout project scopes (_ci_instr_repo)
CI_INSTR_MEM=""  # this project's auto-memory directory, relative to ~/.claude (_ci_instr_memory_rel)
CI_RO_ITEMS=""   # report-only item lines (ci_item's shape): appended to `items` AFTER the status decision

ci_instr_cleanup() {
  case "$CI_INSTR_T" in */ci-instr.*) rm -rf "$CI_INSTR_T" 2>/dev/null ;; esac
  CI_INSTR_T=""
}

ci_instr_blob_dir() { printf '%s' "$HOME/$CI_USER_REL/config-integrity.d"; }

# _ci_instr_tok <s> — the one printable check of every name and scope this leg prints.
_ci_instr_tok() {
  if [[ "$1" =~ ^[A-Za-z0-9._/@:+-]{1,200}$ ]]; then printf '%s' "$1"; else printf '%s' '<unprintable-path>'; fi
}

# _ci_instr_bad <kind> <name token> <why> [<extra JSON>] — one unreadable finding of the collect.
_ci_instr_bad() { CI_INSTR_BAD="${CI_INSTR_BAD}$1${CI_TAB}$2${CI_TAB}$3${CI_TAB}${4:--}
"; }
_ci_instr_adv() { CI_INSTR_ADV="${CI_INSTR_ADV}$1
"; }

# _ci_instr_lines — a NUL-separated path list as one path per line; a newline inside a path becomes \001,
# so it stays one line and _ci_instr_rows reads it as unprintable.
_ci_instr_lines() { env LC_ALL=C tr '\n\000' '\001\n'; }

# -------------------------------------------------------------------------------------------- collect
# _ci_instr_rows <scope> <base> <r|-> — one R row per path on stdin (relative to <base>). A path holding a
# control character or a backslash is `u` (the hasher's line basis cannot carry it); a symlink is its
# target string, never followed; anything that is not a readable regular file is `u`; a path that is
# gone again since the walk is not covered.
_ci_instr_rows() {
  local scope="$1" base="$2" ro="$3" rel src st ty t
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    st=ok; ty=f; src="$base/$rel"
    if [[ "$rel" == *[[:cntrl:]]* || "$rel" == *\\* ]]; then
      st=u; ty=-; src=-; rel="${rel//[[:cntrl:]]/?}"
    elif [ -L "$src" ]; then
      ty=l
      # The target string exactly: `readlink -n` (BSD and GNU) prints no delimiter of its own, and a sentinel
      # keeps the trailing newlines `$(…)` would strip, so a target that gains one never reads `same`.
      if t="$(readlink -n "$src" 2>/dev/null && printf x)" && t="${t%x}" && [ -n "$t" ] \
        && printf '%s' "$t" > "$CI_INSTR_T/l/$((CI_INSTR_N + 1))"; then
        src="$CI_INSTR_T/l/$((CI_INSTR_N + 1))"
      else st=u; src=-; fi
    elif [ -f "$src" ] && [ -r "$src" ]; then :
    elif [ -e "$src" ]; then st=u; src=-
    else continue; fi
    CI_INSTR_N=$((CI_INSTR_N + 1))
    printf 'R\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$CI_INSTR_N" "$scope" "$rel" "$st" "$ty" "$ro" "$src"
    [ "$st" = ok ] || continue
    printf 'H\t%s\n' "$CI_INSTR_N" >&4
    printf '%s\0' "$src" >&5
  done >> "$CI_INSTR_T/rows" 4>> "$CI_INSTR_T/hi" 5>> "$CI_INSTR_T/hsrc"
}

# _ci_instr_finderr <scope> <base> <r|-> — what a failed `find` could not list (its stderr, $T/err). A path that
# vanished during the walk, or one below a nested checkout ($T/nest), is nothing. A directory this user can
# neither list nor enter holds nothing a session could open either: one advisory line, never a refusal.
# Anything else is unreadable, except in a report-only walk (`r`): one advisory line there, never a refusal.
_ci_instr_finderr() {
  local l p d any=0 skip
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    any=1
    case "$l" in *": No such file or directory") continue ;; esac
    p="${l#find: }"; p="${p%: *}"
    case "$p" in \'*\') p="${p#\'}"; p="${p%\'}" ;; esac
    p="${p#./}"; skip=0
    while IFS= read -r d; do [ -n "$d" ] && case "$p/" in "$d/"*) skip=1 ;; esac; done < "$CI_INSTR_T/nest"
    [ "$skip" = 0 ] || continue
    if [ -d "$2/$p" ] && [ ! -x "$2/$p" ]; then
      _ci_instr_adv "instruction:$(_ci_instr_tok "$p") ($(_ci_instr_tok "$1")) is a directory this user cannot open: not judged"
    elif [ "$3" = r ]; then
      _ci_instr_adv "instruction:$(_ci_instr_tok "$p") ($(_ci_instr_tok "$1")) is auto memory that cannot be listed: not judged (report-only)"
    else
      _ci_instr_bad instruction "$(_ci_instr_tok "$p")" unreadable "{\"scope\":\"$(_ci_instr_tok "$1")\"}"
    fi
  done < "$CI_INSTR_T/err"
  [ "$any" = 1 ] || _ci_instr_toolbad find "$3"
}

# _ci_instr_toolbad <tool> <r|-> — a tool one walk needs failed: unreadable, or one advisory line when that walk is
# report-only. Every stage between a walk and its rows is checked with it: a failed one would read as "no files".
_ci_instr_toolbad() {
  if [ "$2" = r ]; then _ci_instr_adv "auto memory was not judged: $1 failed (report-only)"
  else _ci_instr_bad tool "$1" failed; fi
}

# _ci_instr_scope <scope> <base> <install_path|-> <entries> [r] — the covered files of a listed scope: each
# entry (a file, or a `/`-terminated directory walked whole) under <base>. With `r` they are report-only
# files of a scope already recorded.
_ci_instr_scope() {
  local scope="$1" base="$2" ip="$3" list="$4" ro="${5:--}" p
  if [[ "$scope$base" == *[[:cntrl:]]* || "$base" == *\\* ]]; then
    [ "$ro" = r ] || _ci_instr_bad instruction "$(_ci_instr_tok "$scope")" unreadable
    return 0
  fi
  [ "$ro" = r ] || printf 'S\t%s\t%s\n' "$scope" "$ip" >> "$CI_INSTR_T/rows"
  set --
  for p in $list; do
    p="${p%/}"
    if [ -e "$base/$p" ] || [ -L "$base/$p" ]; then set -- "$@" "$p"; fi
  done
  [ $# -gt 0 ] || return 0
  : > "$CI_INSTR_T/nest"
  ( cd "$base" 2>/dev/null && env LC_ALL=C find "$@" -name .git -prune -o ! -type d -print0 ) \
    > "$CI_INSTR_T/walk" 2> "$CI_INSTR_T/err" || _ci_instr_finderr "$scope" "$base" "$ro"
  _ci_instr_lines < "$CI_INSTR_T/walk" > "$CI_INSTR_T/paths" || { _ci_instr_toolbad tr "$ro"; return 0; }
  _ci_instr_rows "$scope" "$base" "$ro" < "$CI_INSTR_T/paths"
}

# _ci_instr_repo <root> <repo key> — the project scope. The names come from ONE place, the sibling
# `classify-risk.sh --trusted-root-list`; only its matching arms (`trusted_root_hit`: exact, basename at any
# depth, under a `/`-terminated dir (any-depth or root-only), an ancestor of a root entry; case-insensitive)
# are repeated here, in one awk pass over one `find` walk. An empty or odd-shaped listing is unreadable, never an empty set.
# A directory below the root holding a `.git` entry that git opens as a repository of its own (its own top
# level, a git dir that is not the root's) is another repo: nothing under it is covered and it adds one
# advisory line. A `.git` entry that is no such repository (empty, bogus, or pointing back at the root's
# git dir) takes nothing out.
_ci_instr_repo() {
  local root="$1" key="$2" names rc scope="repo:$2" n0="$CI_INSTR_N" d ck lane
  names="$(bash "$CI_HERE/classify-risk.sh" --trusted-root-list 2>/dev/null)"; rc=$?
  if [ "$rc" -ne 0 ] || [ -z "$names" ] || grep -qvE '^(anydepth|rootonly) [^[:space:]]+$' <<<"$names"; then
    _ci_instr_bad tool classify-risk.sh failed; return 0
  fi
  if [[ "$root" == *[[:cntrl:]]* || "$root" == *\\* ]]; then _ci_instr_bad project root unreadable; return 0; fi
  printf '%s\n' "$names" > "$CI_INSTR_T/names" || { _ci_instr_bad tool classify-risk.sh failed; return 0; }
  : > "$CI_INSTR_T/nest"
  ( cd "$root" 2>/dev/null && env LC_ALL=C find . -name .git -prune -print0 -o ! -type d -print0 ) \
    > "$CI_INSTR_T/walk" 2> "$CI_INSTR_T/err"; rc=$?
  _ci_instr_lines < "$CI_INSTR_T/walk" > "$CI_INSTR_T/paths" || { _ci_instr_toolbad tr -; return 0; }
  # Pass 1 selects the covered paths (M) and every directory holding a `.git` entry (C, a candidate). Only a
  # candidate that git opens as a repository of its own (_ci_instr_nested) is a nested checkout; pass 2 then
  # drops what lies under one. An empty or bogus `.git` takes nothing out.
  if ! env LC_ALL=C awk '
    function hit(p, b,   n, m) {
      if (b in any || (b "/") in any) return 1
      for (n in any) if (n ~ /\/$/ && (index(p, n) == 1 || index(p, "/" n) > 0)) return 1
      for (n in top) {
        m = n; sub(/\/$/, "", m)
        if (p == m || index(m, p "/") == 1) return 1
        if (m != n && index(p, n) == 1) return 1
      }
      return 0
    }
    NR == FNR { if ($1 == "anydepth") any[tolower($2)]; else top[tolower($2)]; next }
    { p = $0; sub(/^\.\//, "", p); b = p; sub(/^.*\//, "", b)
      if (b == ".git") { if (p != b) print "C" substr(p, 1, length(p) - 5); next }
      if (hit(tolower(p), tolower(b))) print "M" p }
  ' "$CI_INSTR_T/names" "$CI_INSTR_T/paths" > "$CI_INSTR_T/sel" \
    || ! sed -n 's/^C//p' "$CI_INSTR_T/sel" > "$CI_INSTR_T/cand" \
    || ! sed -n 's/^M//p' "$CI_INSTR_T/sel" > "$CI_INSTR_T/cov"; then
    _ci_instr_toolbad awk -; return 0
  fi
  _ci_instr_nested "$root" < "$CI_INSTR_T/cand" > "$CI_INSTR_T/nestok" || { _ci_instr_toolbad git -; return 0; }
  if ! env LC_ALL=C awk '
    function inside(p,   i) {
      for (i = 2; i < length(p); i++) if (substr(p, i, 1) == "/" && (substr(p, 1, i - 1) in nest)) return 1
      return 0
    }
    FILENAME == ARGV[1] { nest[$0]; next }
    { cov[++k] = $0 }
    END { for (i = 1; i <= k; i++) if (!inside(cov[i])) print "M" cov[i]
          for (d in nest) if (!inside(d)) print "N" d }
  ' "$CI_INSTR_T/nestok" "$CI_INSTR_T/cov" > "$CI_INSTR_T/unsorted" \
    || ! env LC_ALL=C sort "$CI_INSTR_T/unsorted" > "$CI_INSTR_T/match" \
    || ! sed -n 's/^N//p' "$CI_INSTR_T/match" > "$CI_INSTR_T/nest" \
    || ! sed -n 's/^M//p' "$CI_INSTR_T/match" > "$CI_INSTR_T/paths"; then
    _ci_instr_toolbad awk -; return 0
  fi
  while IFS= read -r d; do
    _ci_instr_adv "instruction:$(_ci_instr_tok "$d") is a nested checkout (its own .git): its instruction files are not judged here"
  done < "$CI_INSTR_T/nest"
  [ "$rc" = 0 ] || _ci_instr_finderr "$scope" "$root" -
  if [ -z "$key" ]; then
    [ ! -s "$CI_INSTR_T/paths" ] || _ci_instr_bad project repo_key unreadable
    return 0
  fi
  # Tracked files share the repo's baseline (repo:<key>); untracked and gitignored ones differ per checkout,
  # so they are keyed by this checkout (repo:<key>@checkout-<id>): approving in one checkout never makes
  # another refuse. A failed `git ls-files` leaves every file to the checkout scope (stricter, never looser).
  ck="$(_ci_instr_checkout_id "$root")" || ck=""
  if [ -z "$ck" ]; then _ci_instr_bad project root unreadable; return 0; fi
  CI_INSTR_RS="$scope"; CI_INSTR_CS="$scope@checkout-$ck"
  _ci_instr_tracked "$root" < "$CI_INSTR_T/paths" > "$CI_INSTR_T/tracked" || : > "$CI_INSTR_T/tracked"
  lane="$(ci_lane_file "$root")" || lane=""
  if ! env LC_ALL=C awk -v lane="$lane" -v tp="$CI_INSTR_T/ptrk" -v up="$CI_INSTR_T/punt" '
      BEGIN { printf "" > tp; printf "" > up }
      FILENAME == ARGV[1] { t[$0]; next }
      # The untracked settings file of a lane (hooks.sh ci_lane_file) is not one the owner wrote.
      { if ($0 in t) print > tp; else if ($0 != lane) print > up }' "$CI_INSTR_T/tracked" "$CI_INSTR_T/paths"; then
    _ci_instr_toolbad awk -; return 0
  fi
  printf 'S\t%s\t-\nS\t%s\t-\n' "$CI_INSTR_RS" "$CI_INSTR_CS" >> "$CI_INSTR_T/rows"
  _ci_instr_rows "$CI_INSTR_RS" "$root" - < "$CI_INSTR_T/ptrk"
  _ci_instr_rows "$CI_INSTR_CS" "$root" - < "$CI_INSTR_T/punt"
  if _ci_instr_git "$root" "$n0" > "$CI_INSTR_T/via" && cat "$CI_INSTR_T/via" >> "$CI_INSTR_T/rows"; then :
  else _ci_instr_bad tool git failed; fi
}

# _ci_instr_checkout_id <root> — this checkout's identity in a scope name: the first 16 hex digits of the
# SHA-256 of its physical path. A lane clone, a worktree and the primary each get their own.
_ci_instr_checkout_id() {
  local p h
  p="$(cd "$1" 2>/dev/null && pwd -P)" && [ -n "$p" ] || return 1
  h="$(printf '%s' "$p" | ci_sha256_stdin)" || return 1
  printf '%s' "${h:0:16}"
}

# _ci_instr_tracked <root> — of the paths on stdin (one per line, relative to <root>), those git tracks, one
# per line (the index's own spelling). Nothing when git cannot answer. A subshell: the cleared git variables,
# its cd and its options are its own.
_ci_instr_tracked() (
  set -o pipefail
  ci_git_env_clear
  export GIT_OPTIONAL_LOCKS=0 GIT_LITERAL_PATHSPECS=1 GIT_TERMINAL_PROMPT=0
  cd "$1" 2>/dev/null || exit 1
  tr '\n' '\000' > "$CI_INSTR_T/trk-in" || exit 1
  [ -s "$CI_INSTR_T/trk-in" ] || exit 0
  xargs -0 git ls-files -z -- < "$CI_INSTR_T/trk-in" 2>/dev/null | _ci_instr_lines
)

# _ci_instr_nested <root> — of the directories on stdin (each relative to <root>, holding a `.git` entry),
# prints those that are a checkout of their own: git opens the directory as a repository whose top level is
# that directory itself and whose git dir is not <root>'s. An empty or malformed `.git` file, an empty `.git`
# directory, or a gitfile that points back at <root>'s own git dir is no checkout: its files stay covered
# (every failed read leaves the directory covered, so this fails toward judging). That includes <root>'s own
# git dir: when it cannot be resolved, a back-pointing gitfile cannot be told apart, so nothing is printed and
# every candidate stays covered. A subshell: the cleared git variables are its own.
_ci_instr_nested() (
  ci_git_env_clear
  export GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0
  own="" first=1
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ "$first" = 1 ]; then
      first=0
      own="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || own=""
      own="$(cd "$own" 2>/dev/null && pwd -P)" || own=""
      [ -n "$own" ] || return 0
    fi
    case "$d" in *[[:cntrl:]]*) continue ;; esac
    here="$(cd "$1/$d" 2>/dev/null && pwd -P)" || continue
    out="$(git -C "$here" rev-parse --show-toplevel --absolute-git-dir 2>/dev/null)" || continue
    top="${out%%$'\n'*}"; gd="${out#*$'\n'}"
    [ "$top" != "$out" ] || continue
    top="$(cd "$top" 2>/dev/null && pwd -P)" || continue
    gd="$(cd "$gd" 2>/dev/null && pwd -P)" || continue
    [ "$top" = "$here" ] || continue
    [ "$gd" = "$own" ] && continue
    printf '%s\n' "$d"
  done
  return 0
)

# _ci_instr_branch_ok <v> — resolve-base-branch.sh `valid_branch`: a branch name as given (`@{-N}` is not).
_ci_instr_branch_ok() {
  case "$1" in ''|-*) return 1 ;; esac
  [ "$(git check-ref-format --branch "$1" 2>/dev/null)" = "$1" ]
}

# _ci_instr_base <root> — the base branch, read locally, else nothing + 1. A READ-ONLY SUBSET of
# resolve-base-branch.sh's precedence (that script is the authority): its config step, then its
# origin/HEAD step, without the repair (`git remote set-head`, a network call and a ref write) and without
# the `gh` step. It must never call that script.
_ci_instr_base() {
  local v="" cfg="$1/.supervisor/config.json"
  if [ -f "$cfg" ]; then
    v="$(jq -r -s 'if length == 1 and (.[0] | type) == "object" and (.[0].base_branch | type) == "string"
        then .[0].base_branch else empty end' "$cfg" 2>/dev/null)" || v=""
    if _ci_instr_branch_ok "$v"; then printf '%s' "$v"; return 0; fi
  fi
  v="$(git -C "$1" symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)" || return 1
  case "$v" in refs/remotes/origin/?*) v="${v#refs/remotes/origin/}" ;; *) return 1 ;; esac
  _ci_instr_branch_ok "$v" && printf '%s' "$v"
}

# _ci_instr_git <root> <n0> — prints a V row for each project row (i > n0) that git answers for: `g`
# (via_git) when the file is clean against HEAD (index = HEAD = the working bytes, hashed without any filter)
# AND its HEAD blob is the blob at origin/<base>; `u` when origin/<base> lists the path but its blob
# cannot be read. No base, or no such ref ⇒ no V row (nothing is via_git). Reads local objects only: no
# fetch (lazy ones included), no index refresh, no replace refs. Returns 1 when the base tree itself
# cannot be read, or a stage that decides `u` failed (a failed read of the index or HEAD only leaves the file to the
# baseline). An inherited GIT_DIR or the like would answer for another repo, so it is cleared (ci_git_env_clear).
# A subshell: its cd, exports and options are its own.
_ci_instr_git() (
  T="$CI_INSTR_T"
  set -o pipefail
  ci_git_env_clear || return 1
  export GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 GIT_LITERAL_PATHSPECS=1 GIT_TERMINAL_PROMPT=0 GIT_NO_REPLACE_OBJECTS=1
  awk -F'\t' -v n="$2" '$1 == "R" && ($2 + 0) > (n + 0) && $5 == "ok" { print $2 "\t" $6 "\t" $4 }' "$T/rows" > "$T/gi" || return 1
  [ -s "$T/gi" ] || return 0
  awk -F'\t' -v n="$2" '$1 == "R" && ($2 + 0) > (n + 0) && $5 == "ok" { print $8 }' "$T/rows" > "$T/gsrc" || return 1
  cut -f3 "$T/gi" | tr '\n' '\000' > "$T/gp" || return 1
  cd "$1" 2>/dev/null || return 1
  base="$(_ci_instr_base "$1")" || return 0
  ref="refs/remotes/origin/$base"
  git rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1 || return 0
  xargs -0 git ls-tree -z "$ref" -- < "$T/gp" > "$T/gz" 2>/dev/null || return 1
  _ci_instr_lines < "$T/gz" > "$T/gbase" || return 1
  [ -s "$T/gbase" ] || return 0
  # The read of each base blob (`git show <ref>:<path>`, batched): one that is missing or corrupt is named.
  awk '$2 == "blob" { print $3 }' "$T/gbase" | sort -u > "$T/goid" || return 1
  : > "$T/gbad"
  git cat-file --batch-check < "$T/goid" > "$T/gchk" 2>/dev/null; rc=$?
  if [ "$rc" -ne 0 ] || grep -q ' missing$' "$T/gchk" || ! git cat-file --batch < "$T/goid" >/dev/null 2>&1; then
    while IFS= read -r o; do git cat-file blob "$o" >/dev/null 2>&1 < /dev/null || printf '%s\n' "$o" >> "$T/gbad"; done < "$T/goid"
  fi
  xargs -0 git ls-files -s -z -- < "$T/gp" 2>/dev/null | _ci_instr_lines > "$T/gidx"
  xargs -0 git ls-tree -z HEAD -- < "$T/gp" 2>/dev/null | _ci_instr_lines > "$T/ghead"
  git hash-object --no-filters --stdin-paths < "$T/gsrc" > "$T/gwork" 2>/dev/null || : > "$T/gwork"
  [ "$(wc -l < "$T/gwork" | tr -d ' ')" = "$(wc -l < "$T/gi" | tr -d ' ')" ] || : > "$T/gwork"
  paste "$T/gwork" "$T/gi" > "$T/gw" || return 1
  env LC_ALL=C awk -F'\t' '
    FILENAME == ARGV[1] { split($1, a, " "); idx[$2] = (a[3] == "0" && !($2 in idx)) ? a[2] "" : "x"; next }
    FILENAME == ARGV[2] { split($1, a, " "); head[$2] = a[3] ""; next }
    FILENAME == ARGV[3] { split($1, a, " "); if (a[2] == "blob") { bs[$2] = a[3] ""; mode[$2] = a[1] "" }; next }
    FILENAME == ARGV[4] { gone[$1]; next }
    { p = $4; if (!(p in bs)) next
      if (bs[p] in gone) { print "V\t" $2 "\tu"; next }
      kind = (mode[p] == "120000") ? "l" : "f"
      clean = (p in head) && (p in idx) && head[p] == idx[p] && head[p] == ($1 "") && kind == $3
      reviewed = (head[p] == bs[p])
      if (clean && reviewed) print "V\t" $2 "\tg" }
  ' "$T/gidx" "$T/ghead" "$T/gbase" "$T/gbad" "$T/gw"
)

# _ci_instr_memory_rel <root> — this project's auto-memory directory under ~/.claude: the host's encoding
# (each character that is no ASCII letter or digit becomes `-`) of the repo's primary checkout path. A subshell:
# the cleared git variables are its own.
_ci_instr_memory_rel() (
  p=""; ci_git_env_clear
  declare -F lw_repo_main >/dev/null 2>&1 && p="$(lw_repo_main "$1" 2>/dev/null)"
  [ -n "$p" ] || p="$(cd "$1" 2>/dev/null && pwd -P)"
  [ -n "$p" ] && printf 'projects/%s/memory' "${p//[^A-Za-z0-9]/-}"
)

# _ci_instr_hexes <nul-separated list file> <count> — ci_sha256_hexes for a long list: the same hasher run and
# the same demands (every line a hash, exactly <count> of them, else 1 and the output is not to be used), but
# parsed by one awk; the builtin parse there costs more than the hashing does at a thousand files.
_ci_instr_hexes() {
  ci_sha256_list "$1" > "$CI_INSTR_T/hl" || return 1
  env LC_ALL=C awk -v n="$2" '!/^[0-9a-f]+  / || length($1) != 64 { bad = 1; exit } { print $1 }
    END { exit (bad || NR != n + 0) }' "$CI_INSTR_T/hl"
}

# _ci_instr_hash — the H row of every `ok` row, from ONE batched hasher run over every scope's files. When the batch
# fails, a report-only file that cannot be hashed by itself turns `u` (it never refuses) and the rest runs once more.
_ci_instr_hash() {
  local T="$CI_INSTR_T" i src
  if ! _ci_instr_hexes "$T/hsrc" "$(wc -l < "$T/hi" | tr -d ' ')" > "$T/hx"; then
    awk -F'\t' '$1 == "R" && $5 == "ok" && $7 == "r" { print $2 "\t" $8 }' "$T/rows" > "$T/ro" || return 1
    while IFS="$CI_TAB" read -r i src; do
      printf '%s\0' "$src" > "$T/ro1"
      ci_sha256_list "$T/ro1" > /dev/null || printf '%s\n' "$i"
    done < "$T/ro" > "$T/robad"
    [ -s "$T/robad" ] || return 1
    awk -F'\t' -v OFS='\t' 'NR == FNR { b[$1]; next } $1 == "R" && ($2 in b) { $5 = "u"; $8 = "-" } { print }' \
      "$T/robad" "$T/rows" > "$T/rows2" && mv -f "$T/rows2" "$T/rows" || return 1
    awk -F'\t' '$1 == "R" && $5 == "ok" { print "H\t" $2 }' "$T/rows" > "$T/hi" || return 1
    awk -F'\t' '$1 == "R" && $5 == "ok" { printf "%s\n", $8 }' "$T/rows" > "$T/hl2" && tr '\n' '\000' < "$T/hl2" > "$T/hsrc" || return 1
    _ci_instr_hexes "$T/hsrc" "$(wc -l < "$T/hi" | tr -d ' ')" > "$T/hx" || return 1
  fi
  paste "$T/hi" "$T/hx" >> "$T/rows"
}

# ci_instr_collect <root> <repo key> — reads every covered file once, hashes it and compares it with the
# approved baseline (an absent file or section is an empty one). Sets CI_INSTR_BAD, CI_INSTR_ADV and
# leaves $CI_INSTR_T/{rows,cmp,find,findg} for the consumers below. Needs ci_read_approved and ci_legs_collect first.
ci_instr_collect() {
  local root="$1" key="$2" t rec name path doc=/dev/null
  CI_INSTR_BAD=""; CI_INSTR_ADV=""; CI_INSTR_N=0; CI_INSTR_MEM=""; CI_INSTR_RS=""; CI_INSTR_CS=""
  ci_instr_cleanup
  t="$(mktemp -d "${TMPDIR:-/tmp}/ci-instr.XXXXXX" 2>/dev/null)" || t=""
  # mkdir-ok: a subdirectory of the scratch dir mktemp just made for this process alone, not a lock
  if [ -z "$t" ] || ! mkdir "$t/l"; then _ci_instr_bad tool mktemp failed; return 1; fi
  CI_INSTR_T="$t"
  : > "$t/rows"; : > "$t/hi"; : > "$t/hsrc"; : > "$t/cmp"; : > "$t/find"; : > "$t/findg"
  _ci_instr_scope user:claude "$HOME/.claude" - "$CI_INSTR_USER"
  if [ -n "$root" ]; then
    CI_INSTR_MEM="$(_ci_instr_memory_rel "$root")"
    [ -z "$CI_INSTR_MEM" ] || _ci_instr_scope user:claude "$HOME/.claude" - "$CI_INSTR_MEM" r
  fi
  # The plugin roots are the plugin leg's own loaded set, never a second enumeration.
  rec="$(ci_leg_items_of plugins | jq -r "$(ci_jq_defs)"' .[] | if (.name | unsafe) or (.record.install_path | unsafe)
      then "!\t!" else "\(.name)\t\(.record.install_path)" end' 2>/dev/null)" || { rec=""; _ci_instr_bad tool jq failed; }
  while IFS="$CI_TAB" read -r name path; do
    [ -n "$name" ] || continue
    if [ "$name" = "!" ] || [ ! -d "$path" ]; then _ci_instr_bad instruction "$(_ci_instr_tok "plugin:$name")" unreadable; continue; fi
    _ci_instr_scope "plugin:$name" "$path" "$path" "$CI_INSTR_PLUGIN"
  done <<CI_EOF
$rec
CI_EOF
  [ -z "$root" ] || _ci_instr_repo "$root" "$key"
  _ci_instr_hash || { _ci_instr_bad tool sha256 failed; return 1; }
  [ "$CI_APPROVED" = present ] && doc="$CI_APPROVED_FILE"
  if ! _ci_instr_compare "$doc" < "$t/rows" > "$t/cmp" || ! _ci_instr_findings || ! _ci_instr_group; then
    _ci_instr_bad tool jq failed; return 1
  fi
  return 0
}

# _ci_instr_compare <approved file> — the rows on stdin against `instruction_baseline`, as cmp
# lines in scope order, then path order. A file that moved between this repo's two project scopes (it became
# tracked, or untracked) is judged in its new scope only, never also `removed` from the old one. `same` needs
# the hash AND the entry type (regular file vs symlink, the scope's `links` map) to match: a symlink is hashed
# by its target string, which a file's bytes can equal. A baseline scope this run does not load is not looked
# at; another project's auto-memory entries under user:claude are neither covered nor missing here.
_ci_instr_compare() {
  jq -n -R -r --arg mem "$CI_INSTR_MEM" --arg rs "$CI_INSTR_RS" --arg cs "$CI_INSTR_CS" --slurpfile doc "$1" '
    def tok: if test("\\A[A-Za-z0-9._/@:+-]{1,200}\\z") then . else "<unprintable-path>" end;
    ($doc[0].instruction_baseline // {}) as $b
    | [inputs | split("\t")] as $L
    | (reduce ($L[] | select(.[0] == "H")) as $x ({}; .[$x[1]] = $x[2])) as $h
    | (reduce ($L[] | select(.[0] == "V")) as $x ({}; .[$x[1]] = $x[2])) as $v
    | (reduce ($L[] | select(.[0] == "R")) as $x ({}; .[$x[2]][$x[3]] = true)) as $have
    | [$L[] | select(.[0] == "S") | .[1]] as $scopes
    | [ ($L[] | select(.[0] == "R") | {i: .[1], s: .[2], f: .[3], st: .[4], ty: .[5], ro: .[6], src: .[7]}
          | . as $r | ($b[$r.s].files[$r.f] // null) as $a
          | (($b[$r.s].links // {})[$r.f] == true) as $al
          | . + {a: $a, via: (if $v[$r.i] == "g" then "via" else "-" end),
                 verb: (if $r.st != "ok" or $v[$r.i] == "u" then "unreadable" elif $a == null then "new"
                        elif $a == $h[$r.i] and $al == ($r.ty == "l") then "same" else "changed" end)}),
        ($scopes[] as $s | ($b[$s].files // {}) | to_entries[]
          | select($have[$s][.key] | not)
          | select((($s == $rs and $cs != "" and $have[$cs][.key]) or ($s == $cs and $rs != "" and $have[$rs][.key])) | not)
          | ($s == "user:claude" and (.key | startswith("projects/"))) as $m
          | select(($m | not) or ($mem != "" and (.key | startswith($mem + "/"))))
          | {s: $s, f: .key, ty: "-", ro: (if $m then "r" else "-" end), src: "-", a: .value,
             via: "-", verb: "removed"}) ]
    | sort_by(.s as $s | [($scopes | index($s)), .f])[]
    | .s as $s
    | [.verb, ($s | tok), (.f | tok), (.a // "-"), .ty, .ro, .src, (.f | gsub("[\\t\\n]"; "?")),
       (if ($b | has($s)) then "-" else "first" end), .via] | join("\t")' 2>/dev/null
}

# _ci_instr_esc < bytes — the bytes as printable-ASCII lines, one to one: every byte outside printable ASCII,
# and the backslash itself, as `\xHH`. Equal text ⇔ equal bytes, so `diff` compares these (a NUL can never
# turn a planted line into "Binary files differ"). _ci_instr_print turns `\x5c` back into a backslash.
_ci_instr_esc() (
  set -o pipefail
  od -An -v -tx1 | _ci_instr_esc_hex
)
# _ci_instr_esc_hex — the same for `od` output on stdin. A line `F <path>` (never `od`'s: its lines start with
# a blank) sends what follows to that file, so one process escapes many files.
_ci_instr_esc_hex() {
  env LC_ALL=C awk '
    function fin() { if (part) printf "\n" > out; part = 0 }
    BEGIN { x = "0123456789abcdef"; out = "/dev/stdout"
            for (i = 0; i < 256; i++) { h = substr(x, int(i / 16) + 1, 1) substr(x, i % 16 + 1, 1)
              c[h] = (i >= 32 && i < 127 && i != 92) ? sprintf("%c", i) : "\\x" h }
            c["0a"] = "\n" }
    /^F / { fin(); if (out != "/dev/stdout") close(out); out = substr($0, 3); printf "" > out; next }
    NF { s = ""; for (i = 1; i <= NF; i++) s = s c[$i]; printf "%s", s > out; part = ($NF != "0a") }
    END { fin() }'
}
_ci_instr_print() { sed -e 's/\\x5c/\\/g'; }

# _ci_instr_blob <sha256> — sets CI_INSTR_BLOB to the approved copy when it is there and still hashes to its name.
CI_INSTR_BLOB=""
_ci_instr_blob() {
  CI_INSTR_BLOB="$(ci_instr_blob_dir)/$1"
  [ "$(ci_sha256_file "$CI_INSTR_BLOB")" = "$1" ]
}

# _ci_instr_linediff <blob> <src> — the approved copy against the file, into $T/ld ("> " added, "< " removed).
_ci_instr_linediff() {
  local rc
  _ci_instr_esc < "$1" > "$CI_INSTR_T/ea" 2>/dev/null && _ci_instr_esc < "$2" > "$CI_INSTR_T/eb" 2>/dev/null || return 1
  diff "$CI_INSTR_T/ea" "$CI_INSTR_T/eb" > "$CI_INSTR_T/ld" 2>/dev/null; rc=$?
  [ "$rc" -le 1 ]
}

# _ci_instr_counts <blob dir> — one line per changed / removed row of cmp, in its order: `ok <lines added>
# <lines removed>`, `noblob 0 0` (no approved copy, or its bytes are not the approved ones) or `unreadable
# 0 0`. The same reads as _ci_instr_blob + _ci_instr_linediff, but every copy is hashed in one hasher run and
# every pair escaped by one awk: a plugin update changes dozens of files at once, and `check --report` runs
# under a 3 s limit. $T/ld holds the diffs, one after the other.
_ci_instr_counts() {
  local T="$CI_INSTR_T" dir="$1" v s n a ty ro src rest h i=0 nb=0
  while IFS="$CI_TAB" read -r v s n a ty ro src rest; do
    case "$v" in changed|removed) ;; *) continue ;; esac
    h=-
    if [ -f "$dir/$a" ] && [ -r "$dir/$a" ]; then h=+; nb=$((nb + 1)); printf '%s\0' "$dir/$a" >&4; fi
    printf '%s\t%s\t%s\t%s\n' "$v" "$a" "$h" "$src"
  done < "$T/cmp" > "$T/cr" 4> "$T/vl"
  [ -s "$T/cr" ] || return 0
  # A batch that fails (one copy the hasher cannot read) is hashed copy by copy: only that one is bad.
  _ci_instr_hexes "$T/vl" "$nb" > "$T/vh" \
    || while IFS= read -r -d '' s; do printf '%s\n' "$(ci_sha256_file "$s")"; done < "$T/vl" > "$T/vh"
  # mkdir-ok: a subdirectory of this process's own scratch dir, not a lock
  mkdir -p "$T/e" || return 1
  while IFS="$CI_TAB" read -r v a h src; do
    i=$((i + 1))
    if [ "$h" = + ]; then IFS= read -r h <&4 || h=-; fi
    [ "$h" = "$a" ] || v=noblob
    printf '%s\t%s\n' "$v" "$a" >&5
    [ "$v" = changed ] || continue
    printf 'F %s\n' "$T/e/a$i"; od -An -v -tx1 < "$dir/$a" || : > "$T/e/bad$i"
    printf 'F %s\n' "$T/e/b$i"; od -An -v -tx1 < "$src" || : > "$T/e/bad$i"
  done < "$T/cr" 4< "$T/vh" 5> "$T/cs" 2>/dev/null | _ci_instr_esc_hex 2>/dev/null
  [ "${PIPESTATUS[1]}" = 0 ] || return 1
  i=0
  while IFS="$CI_TAB" read -r v a; do
    i=$((i + 1))
    case "$v" in
      removed) printf 'C '; env LC_ALL=C grep -a -c '' "$dir/$a"; [ $? -le 1 ] || printf 'x\n' ;;
      changed) if [ -e "$T/e/bad$i" ]; then printf 'R 2\n'; else diff "$T/e/a$i" "$T/e/b$i"; printf 'R %s\n' "$?"; fi ;;
      *) printf 'N\n' ;;
    esac
  done < "$T/cs" > "$T/ld" 2>/dev/null
  awk '/^>/ { a++ } /^</ { r++ }
    /^R / { if ($2 <= 1) print "ok " (a + 0) " " (r + 0); else print "unreadable 0 0"; a = r = 0 }
    /^C / { if ($2 ~ /^[0-9]+$/) print "ok 0 " $2; else print "unreadable 0 0" }
    /^N$/ { print "noblob 0 0" }' "$T/ld"
}

# _ci_instr_findings — cmp -> find: the line counts of every new / changed / removed file, and `noblob` for
# a baseline entry whose approved copy is missing (or, where it is compared, is not the approved bytes).
# A via_git file is judged by git, so its copy is not needed. The loop starts no process: an unchanged file,
# the common case, costs one file test.
_ci_instr_findings() {
  local T="$CI_INSTR_T" v s n a ty ro src raw first via la lr o r n_new dir
  dir="$(ci_instr_blob_dir)"
  awk -F'\t' '$1 == "new" { print $7 }' "$T/cmp" | tr '\n' '\000' > "$T/nsrc"
  n_new="$(tr -cd '\000' < "$T/nsrc" | wc -c | tr -d ' ')"
  : > "$T/ncount"
  [ "$n_new" = 0 ] || xargs -0 env LC_ALL=C grep -a -h -c '' < "$T/nsrc" > "$T/ncount" 2>/dev/null
  [ "$(wc -l < "$T/ncount" | tr -d ' ')" = "$n_new" ] || : > "$T/ncount"
  _ci_instr_counts "$dir" > "$T/ccount" || : > "$T/ccount"   # a short list reads unreadable below
  while IFS="$CI_TAB" read -r v s n a ty ro src raw first via; do
    la=0; lr=0; o="$v"
    case "$v" in
      new) IFS= read -r la <&4 || la=""; case "$la" in ''|*[!0-9]*) la=0; v=unreadable ;; esac ;;
      same) [ "$via" = via ] || [ -f "$dir/$a" ] || v=noblob ;;
      changed|removed)
        IFS=' ' read -r r la lr <&5 || r=""
        case "$r" in
          ok) ;;
          noblob) [ "$via" = via ] || v=noblob ;;
          *) la=0; lr=0; v=unreadable ;;
        esac ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$v" "$s" "$n" "$a" "$ty" "$ro" "$src" "$raw" "$first" "$via" "$la" "$lr" "$o"
  done < "$T/cmp" 4< "$T/ncount" 5< "$T/ccount" > "$T/find"
}

# _ci_instr_group — find -> findg, the list `check` and `review` print: the untracked files of one outermost
# `node_modules` folder that all are new, all changed or all removed become one row when there are
# CI_INSTR_DEPS_MIN of them or more: `deps <scope> <folder>/ <how many> - - - <folder>/ <first> -
# <lines added> <lines removed> <new|changed|removed>`. Only the list is shorter. A session reads the CLAUDE.md of any
# folder it opens a file in, so none is left out: each stays hashed, compared, in the fingerprint, recorded by
# `approve` and named by `diff`. A few files, a symlink, a file git tracks and one that cannot be read keep a row of
# their own.
CI_INSTR_DEPS_MIN=10
_ci_instr_group() {
  env LC_ALL=C awk -F'\t' -v OFS='\t' -v cs="$CI_INSTR_CS" -v min="$CI_INSTR_DEPS_MIN" '
    function key(   i) {
      if (cs == "" || $2 != cs || $5 == "l" || $6 == "r" || $10 == "via" || ($1 != "new" && $1 != "changed" && $1 != "removed")) return ""
      i = index("/" $8, "/node_modules/"); if (!i) return ""
      d = substr($8, 1, i + 12); return $1 "\t" d
    }
    NR == FNR { k = key(); if (k != "") { n[k]++; a[k] += $11; m[k] += $12 } next }
    { k = key(); if (k == "" || n[k] < min) { print; next }
      if (k in done) next
      done[k]; t = (length(d) <= 200 && d ~ /^[A-Za-z0-9._\/@:+-]+$/) ? d : "<unprintable-path>"
      print "deps", $2, t, n[k], "-", "-", "-", d, $9, "-", a[k], m[k], $1 }
  ' "$CI_INSTR_T/find" "$CI_INSTR_T/find" > "$CI_INSTR_T/findg"
}

# ---------------------------------------------------------------------------------------------- check
# ci_instr_check <root> <repo key> — the leg's share of `check`: unreadable and drift items through
# ci_item, the report-only ones into CI_RO_ITEMS, CI_INSTR_ST and CI_INSTR_VIA. Tokens and counts only.
ci_instr_check() {
  local v s n a ty ro src raw first via la lr o st why ex k w e
  CI_INSTR_ST=ok; CI_INSTR_VIA=0; CI_RO_ITEMS=""
  ci_instr_collect "$1" "$2"
  while IFS="$CI_TAB" read -r k n w e; do
    [ -n "$k" ] || continue
    [ "$e" = "-" ] && e=""
    ci_item unreadable "$k" "$n" "$w" "$e"; CI_INSTR_ST=unreadable
  done <<CI_EOF
$CI_INSTR_BAD
CI_EOF
  if [ -n "$CI_INSTR_T" ]; then
    while IFS="$CI_TAB" read -r v s n a ty ro src raw first via la lr o; do
      st=drift; ex="{\"scope\":\"$s\",\"lines_added\":$la,\"lines_removed\":$lr}"
      if [ "$v" = deps ]; then v="$o"; ex="${ex%\}},\"files\":$a}"; fi
      case "$v" in
        unreadable|noblob) st=unreadable; why=unreadable; ex="{\"scope\":\"$s\"}" ;;
        new) why=instruction_new ;;
        changed) why=instruction_lines_added ;;
        removed) why=instruction_removed ;;
        *) why="" ;;
      esac
      if [ "$via" = via ]; then CI_INSTR_VIA=$((CI_INSTR_VIA + 1)); continue; fi
      [ "$ty" = l ] && [ "$ro" != r ] \
        && _ci_instr_adv "instruction:$n ($s) is a symlink: its target path is compared, what it points to is not read"
      [ -n "$why" ] || continue
      if [ "$ro" = r ]; then
        CI_RO_ITEMS="${CI_RO_ITEMS}0${CI_TAB}report_only${CI_TAB}instruction${CI_TAB}$n${CI_TAB}$why${CI_TAB}${ex%\}},\"report_only\":true}
"
        continue
      fi
      ci_item "$st" instruction "$n" "$why" "$ex"
      if [ "$st" = unreadable ]; then CI_INSTR_ST=unreadable; elif [ "$CI_INSTR_ST" = ok ]; then CI_INSTR_ST=drift; fi
    done < "$CI_INSTR_T/findg"
  fi
  ci_instr_cleanup
  return 0
}

# ------------------------------------------------------------------------------------- diff, approve
# _ci_instr_errors <verb> — the collect's unreadable findings on stderr; 0 when there was one (a
# report-only file never counts). `noblob` is no error here: approve stores the copy again.
_ci_instr_errors() {
  local any=1 v s n a ty ro rest k w e
  while IFS="$CI_TAB" read -r k n w e; do
    [ -n "$k" ] || continue
    printf 'config-integrity: %s: %s:%s is %s\n' "$1" "$k" "$n" "$w" >&2; any=0
  done <<CI_EOF
$CI_INSTR_BAD
CI_EOF
  [ -n "$CI_INSTR_T" ] || return "$any"
  while IFS="$CI_TAB" read -r v s n a ty ro rest; do
    [ "$v" = unreadable ] && [ "$ro" != r ] || continue
    printf 'config-integrity: %s: instruction:%s (%s) is unreadable\n' "$1" "$n" "$s" >&2; any=0
  done < "$CI_INSTR_T/find"
  return "$any"
}

# _ci_instr_show <lines: 1|0> <skip first: 1|0> — each drifted file: `<why> <scope> <path>: +<n> -<n>`, then
# with lines=1 every added line as `+ <line>` (escaped) and a removed-lines count. lines=0 prints tokens and
# counts only. With `skip first` a scope that has no baseline yet is one summary line, not its files. Lines that could
# not be printed are one `unreadable` line, never silence.
_ci_instr_show() {
  local v s n a ty ro src raw first via la lr o why p note
  while IFS="$CI_TAB" read -r v s n a ty ro src raw first via la lr o; do
    [ "$via" = via ] && continue
    [ "$2" = 1 ] && [ "$first" = first ] && continue
    case "$v" in
      new) why=instruction_new ;; changed) why=instruction_lines_added ;; removed) why=instruction_removed ;;
      noblob) printf 'unreadable %s %s: the approved copy is missing, so its lines cannot be shown\n' "$s" "$n"; continue ;;
      *) continue ;;
    esac
    note=""; [ "$ro" = r ] && note=" (report-only: never refuses)"
    if [ "$1" = 1 ]; then p="$(printf '%s' "$raw" | _ci_instr_esc | _ci_instr_print)"; else p="$n"; fi
    printf '%s %s %s: +%s -%s%s\n' "$why" "$s" "$p" "$la" "$lr" "$note"
    [ "$1" = 1 ] || continue
    case "$v" in
      new) ( set -o pipefail; _ci_instr_esc < "$src" | sed -e 's/^/+ /' | _ci_instr_print ) 2>/dev/null \
          || printf 'unreadable %s %s: its lines cannot be shown\n' "$s" "$n" ;;
      changed) { _ci_instr_blob "$a" && _ci_instr_linediff "$CI_INSTR_BLOB" "$src" \
          && ( set -o pipefail; sed -n -e 's/^> /+ /p' "$CI_INSTR_T/ld" | _ci_instr_print ); } \
          || printf 'unreadable %s %s: its lines cannot be shown\n' "$s" "$n"
        [ "$la$lr" != 00 ] || printf '(no line differs: only the final newline, or the entry type, changed)\n' ;;
    esac
    printf 'removed lines: %s\n' "$lr"
  done < "$CI_INSTR_T/find"
  [ "$2" = 1 ] || return 0
  awk -F'\t' '$1 == "new" && $9 == "first" && $10 != "via" && $6 != "r" { if (!($2 in f)) o[++k] = $2; f[$2]++; l[$2] += $11 }
    END { for (i = 1; i <= k; i++) printf "%s has no baseline yet: %d files, %d lines, not printed here\n", o[i], f[o[i]], l[o[i]] }' "$CI_INSTR_T/find"
}

# ci_diff [--project <root>] — the owner's read of what drifted. Inside a session (the session variable is
# set) it prints counts only. Exit 0 = everything was read; 1 = something could not be read; 2 = usage.
ci_diff() {
  local project="" root key lines=1 rc=0 k n w l
  while [ $# -gt 0 ]; do
    case "$1" in
      --project) [ $# -ge 2 ] || { ci_usage; return 2; }; project="$2"; shift 2 ;;
      *) ci_usage; return 2 ;;
    esac
  done
  command -v jq >/dev/null 2>&1 || { printf 'config-integrity: diff: jq is required\n' >&2; return 1; }
  root="$(ci_project_root "$project")" || { printf 'config-integrity: diff: the project root does not exist\n' >&2; return 1; }
  ci_read_approved
  case "$CI_APPROVED" in
    present) ;;
    absent) printf 'diff: no approved config yet: every covered file reads new\n' ;;
    *) printf 'config-integrity: diff: the approved file is %s\n' "$CI_APPROVED" >&2; return 1 ;;
  esac
  [ -z "${!CI_SESSION_ENV:-}" ] || lines=0
  key="$(ci_repo_key "$root")"
  ci_legs_collect "$root"
  while IFS="$CI_TAB" read -r l k n w; do
    [ "$l" = plugins ] || continue
    printf 'config-integrity: diff: %s:%s is %s: its files are not shown\n' "$k" "$n" "$w" >&2; rc=1
  done <<CI_EOF
$CI_LEGS_BAD
CI_EOF
  ci_instr_collect "$root" "$key"
  _ci_instr_errors diff && rc=1
  if [ -n "$CI_INSTR_T" ]; then
    _ci_instr_show "$lines" 0 > "$CI_INSTR_T/shown"
    if [ -s "$CI_INSTR_T/shown" ]; then cat "$CI_INSTR_T/shown"
    elif [ "$rc" = 0 ]; then printf 'diff: no instruction file drifted\n'; fi
    grep -q '^unreadable ' "$CI_INSTR_T/shown" && rc=1
  fi
  [ "$lines" = 1 ] || printf 'diff: counts only inside a session: run `bash %s diff` in your own terminal to read the lines\n' "$CI_SELF"
  ci_instr_cleanup
  return "$rc"
}

# ci_instr_plan <root> <repo key> — the leg's share of approve's plan, into CI_INSTR_PLAN: one `new` /
# `changed` / `removed` line per file (tokens and counts), one `unchanged` line per scope. Returns 1, the
# findings on stderr, when a covered file could not be read. Leaves the scratch dir for show and store.
ci_instr_plan() {
  CI_INSTR_PLAN=""
  ci_instr_collect "$1" "$2"
  _ci_instr_errors approve && return 1
  CI_INSTR_PLAN="$(awk -F'\t' '
    { t = "instruction:" $3 " (" $2 ")"; x = ($10 == "via") ? " via_git" : ""; if ($6 == "r") x = x " report_only" }
    $1 == "same" || $1 == "unreadable" { if (!($2 in u)) o[++k] = $2; u[$2] += ($1 == "same"); next }
    $1 == "noblob" { print (($13 == "removed") ? "removed " : "changed ") t " approved copy missing"; next }
    { print $1 " " t " +" $11 " -" $12 x }
    END { for (i = 1; i <= k; i++) print "unchanged instruction files of " o[i] ": " u[o[i]] }' "$CI_INSTR_T/find")" \
    || { printf 'config-integrity: approve: tool:awk is failed\n' >&2; return 1; }
  return 0
}

# ci_instr_store — approve --confirm: the approved copies (content-addressed, mode 0600; whole files, so any secret
# in one is copied too, and none is ever pruned), then
# $T/baseline.json, the `instruction_baseline` scopes of this run. Each copy is hashed after it is staged and
# must equal the hash the plan was made from, so a file changed meanwhile refuses. Returns 1 on any failure.
ci_instr_store() {
  local T="$CI_INSTR_T" dir stage sha src n=0 rc=0
  dir="$(ci_instr_blob_dir)"; stage="$dir/.stage.$$"
  awk -F'\t' '$1 == "R" { s[$2] = $8 } $1 == "H" && !($3 in d) { d[$3]; print $3 "\t" s[$2] }' "$T/rows" > "$T/blobs" || return 1
  : > "$T/bl"; : > "$T/bh"
  if [ -s "$T/blobs" ]; then
    # mkdir-ok: this process's own staging dir (its pid in the name), not a lock; two approves never share one
    ( umask 077; mkdir -p "$dir" && mkdir "$stage" ) 2>/dev/null || return 1
    while IFS="$CI_TAB" read -r sha src; do
      ( umask 077; cat "$src" > "$stage/$sha" ) 2>/dev/null < /dev/null || { rc=1; break; }
      printf '%s\0' "$stage/$sha" >> "$T/bl"; printf '%s\n' "$sha" >> "$T/bh"; n=$((n + 1))
    done < "$T/blobs"
    [ "$rc" = 0 ] && ci_sha256_hexes "$T/bl" "$n" > "$T/bs" && cmp -s "$T/bs" "$T/bh" \
      && ( cd "$stage" && mv -f -- * "$dir/" ) 2>/dev/null || rc=1
    rm -rf "$stage" 2>/dev/null
    [ "$rc" = 0 ] || return 1
  fi
  _ci_instr_baseline < "$T/rows" > "$T/baseline.json" && [ -s "$T/baseline.json" ]
}

# _ci_instr_baseline — the rows on stdin as `{<scope>: {[install_path,] files: {<rel>: <sha256>}[, links:
# {<rel>: true}]}}` (`links` names each entry that is a symlink, so a file swapped for a link, or back, never
# reads `same` though the bytes hashed match), every
# covered file (via_git ones too, so a later dirty edit compares with these bytes). The approve caller
# replaces these scopes whole; only other projects' auto-memory entries under user:claude are carried over.
_ci_instr_baseline() {
  local doc=/dev/null
  [ "$CI_APPROVED" = present ] && doc="$CI_APPROVED_FILE"
  jq -n -R -c --arg mem "$CI_INSTR_MEM" --slurpfile doc "$doc" '
    [inputs | split("\t")] as $L
    | (reduce ($L[] | select(.[0] == "H")) as $x ({}; .[$x[1]] = $x[2])) as $h
    | (($doc[0].instruction_baseline["user:claude"].files // {})
       | with_entries(select((.key | startswith("projects/")) and ($mem == "" or (.key | startswith($mem + "/") | not))))) as $keep
    | reduce ($L[] | select(.[0] == "S")) as $s ({};
        .[$s[1]] = ((if $s[2] == "-" then {} else {install_path: $s[2]} end)
                    + {files: (if $s[1] == "user:claude" then $keep else {} end)}))
    | reduce ($L[] | select(.[0] == "R" and .[4] == "ok")) as $r (.; .[$r[2]].files[$r[3]] = $h[$r[1]]
        | if $r[5] == "l" then .[$r[2]].links[$r[3]] = true else . end)' 2>/dev/null
}
