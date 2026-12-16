# ==================================================================================================
# The evidence-file reader of the shared Validation reader (_lanes_validation_rows in readiness.sh): a
# `## Validation` step a READABLE PR body leaves NOT-RUN is looked up in the committed
# `docs/evidence/*.md` files of the PR — the root's, or a sub-package's `<pkg>/docs/evidence/*.md` (`<pkg>` one
# top-level directory; deeper paths and `docs/evidence/<sub>/` are never read). The PR body is read first and
# its PASS / FAIL is final; an unreadable body is never looked up (it might hold that final FAIL, so a file
# can never lift it — fail CLOSED); this module only ever adds to a NOT-RUN row's evidence text, or replaces
# that row's status.
# validation-gate and lane-readiness reach it only through that one reader (no second parser).
#
# The declared verdict line — the ONLY thing read from an evidence file:
#   `Verdict: <PASS|FAIL|NOT-RUN> for <item> Validation <n>`   (labelled) or `… for Validation <n>`
#   (unlabelled); a whole line at column 0, outside any ``` / ~~~ fence, trailing whitespace allowed;
#   one line per step, a file may carry several. A `Verdict:` line inside a fence is output, never a
#   declaration; a line that starts `Verdict:` but does not match the form declares nothing. The step and
#   the result are never inferred from headings or from words in the output: a declared PASS whose
#   pasted output says FAIL (a fixture expected to fail) is a PASS.
# Item scope: `<item>` is one token; it names the gated item when its basename, after a leading `./` and a
#   trailing `.md` are stripped, equals the item file's stem (so the stem, the repo-relative path and the
#   path with `.md` all match). A line labelled for another item is ignored completely (neither PASS nor
#   FAIL). An unlabelled line counts only in a file whose `changeType` in the changed-file list is ADDED;
#   in a MODIFIED / RENAMED / other or missing-changeType file it declares nothing, and the step's NOT-RUN
#   text says `<path>: unlabelled verdict in a file this PR does not add — name the item`. LIMIT: two
#   items in different folders with the same stem share a label.
# Its fenced output: a labelled line's fence must open after it and before the next column-0 `Verdict:`
#   line of any form or label (lines with the same label and only blank lines between them share the fence
#   that follows), so another story's fence in a shared file never stands in for it — a labelled PASS with
#   none is `declared but no output`. An unlabelled line (only ever counted in an ADDED file) needs a fence
#   anywhere in the file. LIMIT: a fence after the line that no Verdict line separates from it counts, even
#   under another heading.
# Fail CLOSED: no PR, a PR value that is not a https://github.com/<owner>/<repo>/pull/<n> URL, an
#   unreadable changed-file list, directory listing or candidate file, or a candidate name outside
#   [A-Za-z0-9._-] makes EVERY looked-up step NOT-RUN with the reason (an unread file might declare
#   FAIL, so it can never count). HONEST LIMIT: `gh pr view --json files` may cap the changed-file list
#   on a very large PR; a file missed that way leaves its step NOT-RUN, never a false PASS. GitHub
#   Enterprise hosts are not parsed (fail CLOSED).
# gh call shapes (all through the one seam, $LANES_GH, stdin from /dev/null — the caller reads its rows
# from a pipe): `pr view <pr> --json headRefOid,files`; `api repos/<o>/<r>/contents/<dir>?ref=<sha>` once per
# evidence dir (`docs/evidence` or `<pkg>/docs/evidence`) holding a changed path that is not DELETED (none when
# the PR changes no such file; a deletion-only dir may be gone at the head, a 404, and holds no candidate; a
# `<pkg>` name outside [A-Za-z0-9._-] is never listed — fail CLOSED); `api -H 'Accept: application/vnd.github.raw'
# repos/<o>/<r>/contents/<path>?ref=<sha>` per candidate. Called lazily: a PR whose body evidences every
# step makes none of them. The results are cached in <evdir> (the caller's temp dir), so the calls run
# once per reader run however many steps are looked up.
# Every NOT-RUN text ends in the remedy: add `Verdict: PASS for <item-stem> Validation <n>` and the fenced
# output to the step's docs/evidence/ or <pkg>/docs/evidence/ file — never "paste into the PR body". Texts hold no tab, `|` or newline.

_LANES_EV_PASS="declared PASS with fenced output in "   # the PASS text's prefix; validation-gate's `ok` line reads the file after it

# _lanes_ev_set <evdir> <state> <reason> — the cache's verdict line: closed (unreadable) | none (no
# candidate) | ok (declarations parsed into <evdir>/decl).
_lanes_ev_set() { printf '%s\t%s\n' "$2" "$3" > "$1/state" 2>/dev/null; }

# _lanes_ev_parse <file> <path> <changeType> — one TSV row per declared verdict line: n<TAB>verdict<TAB>path
# <TAB>fenced<TAB>failword<TAB>label<TAB>changeType (fenced: for a LABELLED line, a fence opens after its
# group and before the next column-0 `Verdict:` line outside a fence (declared or not) — a group is a run of
# declared lines with one label (normalised as _lanes_ev_step does) and only blank lines between them, so
# `Verdict: … for two Validation 2` + `… for two Validation 3` over one fence both count; for an
# unlabelled line, the file holds a fence anywhere; failword: a fenced line shows the word FAIL; label: the
# line's <item> token, empty when unlabelled; changeType: the file's, empty when the list carries none). A
# file with no declared line prints one row with n `-`, so the caller can name it.
_lanes_ev_parse() {
  local own=0
  own=1   # ev-own-fence: a labelled line needs its own group's fence
  awk -v p="$2" -v ct="$3" -v own="$own" '
    { wasin = inf; fl = ($0 ~ /^[ \t]*(```|~~~)/) }
    fl { x = $0; sub(/^[ \t]*/, "", x); c = substr(x, 1, 3); pv = 0
         if (!inf) { inf = 1; fc = c; fen = 1; if (g) gf[g] = 1 } else if (c == fc) inf = 0; next }
    wasin { if ($0 ~ /(^|[^A-Za-z0-9_])FAIL([^A-Za-z0-9_]|$)/) fw = 1; next }
    /^Verdict: (PASS|FAIL|NOT-RUN) for Validation [0-9]+[ \t\r]*$/ { if (!pv || gl != "") g++; gl = ""; pv = 1; k++; gi[k] = g; d[k] = ($5 + 0) "\t" $2 "\t" "\t"; next }
    /^Verdict: (PASS|FAIL|NOT-RUN) for [^ \t]+ Validation [0-9]+[ \t\r]*$/ { l = $4; sub(/^\.\//, "", l); sub(/\.md$/, "", l); sub(/.*\//, "", l)
         if (!pv || l != gl) g++; gl = l; pv = 1; k++; gi[k] = g; d[k] = ($6 + 0) "\t" $2 "\t" $4 "\t"; next }
    /^Verdict:/ { g++; pv = 0; next }
    /^[ \t\r]*$/ { next }
    { pv = 0 }
    END { if (!k) print "-\t-\t" p "\t" (fen + 0) "\t" (fw + 0) "\t\t" ct
          for (i = 1; i <= k; i++) { split(d[i], a, "\t"); f = (own && a[3] != "" ? gf[gi[i]] : fen)
            print a[1] "\t" a[2] "\t" p "\t" (f + 0) "\t" (fw + 0) "\t" a[3] "\t" ct } }' "$1"
}

# _lanes_ev_load <evdir> <pr> — fills the cache once: <evdir>/state, <evdir>/decl. Always returns 0; a
# failure is a `closed` state, never a missing one.
_lanes_ev_load() {
  local d="$1" pr="$2" re slug view sha lst f i=0 sha7 evre ed del
  re='^https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9._-]+)/pull/[0-9]+$'
  mkdir -p "$d" 2>/dev/null && : > "$d/decl" 2>/dev/null || return 0
  if [ -z "$pr" ]; then _lanes_ev_set "$d" closed "evidence files unreadable: no PR recorded"; return 0; fi
  if ! [[ $pr =~ $re ]]; then _lanes_ev_set "$d" closed "evidence files unreadable: the PR value is not a https://github.com/<owner>/<repo>/pull/<n> URL"; return 0; fi
  slug="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
  view="$("$LANES_GH" pr view "$pr" --json headRefOid,files 2>/dev/null </dev/null)" || view=""
  jq -e 'type == "object" and (.headRefOid | type == "string" and test("^[0-9a-f]{7,40}$")) and (.files | type == "array")' >/dev/null 2>&1 <<<"$view" || { _lanes_ev_set "$d" closed "evidence files unreadable: the PR's changed-file list ($pr)"; return 0; }   # ev-closed: unreadable list
  sha="$(jq -r '.headRefOid // empty' <<<"$view" 2>/dev/null)"; sha7="${sha:0:7}"
  jq -r '.files[]? | .path // empty' <<<"$view" > "$d/changed" 2>/dev/null
  jq -r '.files[]? | select(.path | type == "string") | [.path, (.changeType // "" | tostring)] | @tsv' <<<"$view" > "$d/ctype" 2>/dev/null
  evre='^([^/]+/)?docs/evidence/[^/]+\.md$'   # ev-pkg: a sub-package's <pkg>/docs/evidence/*.md counts too
  if ! grep -qE "$evre" "$d/changed" 2>/dev/null; then
    _lanes_ev_set "$d" none "the PR adds or changes no docs/evidence/*.md file"; return 0
  fi
  # One listing per evidence dir the PR touches (the root's, a sub-package's), each read at the head. A dir
  # whose changed evidence paths are all DELETED is never listed: it may be gone at the head, where the
  # Contents API answers 404, which would read as unreadable; it holds no candidate either way.
  : > "$d/cand"
  del=""
  del=DELETED   # ev-skip-deleted: a deletion-only dir is never listed
  while IFS= read -r ed; do
    case "$ed" in *[!A-Za-z0-9._/-]*) _lanes_ev_set "$d" closed "evidence files unreadable: a package directory name outside A-Z a-z 0-9 . _ - above docs/evidence/"; return 0 ;; esac   # ev-pkg-name: never listed
    lst="$("$LANES_GH" api "repos/$slug/contents/$ed?ref=$sha" 2>/dev/null </dev/null)" || lst=""
    if ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$lst"; then
      _lanes_ev_set "$d" closed "evidence files unreadable: the $ed/ listing at $sha7"; return 0
    fi
    jq -r '.[] | select(.type == "file") | .path // empty' <<<"$lst" 2>/dev/null | grep -E "$evre" >> "$d/cand"
  done < <(EV_RE="$evre" awk -F'\t' -v del="$del" '$1 ~ ENVIRON["EV_RE"] && !(del != "" && $2 == del) { sub(/\/[^\/]*$/, "", $1); print $1 }' "$d/ctype" 2>/dev/null | sort -u)
  grep -Fx -f "$d/changed" "$d/cand" > "$d/cand.f"; mv -f "$d/cand.f" "$d/cand"   # ev-filter: changed-only
  if [ ! -s "$d/cand" ]; then _lanes_ev_set "$d" none "the PR adds or changes no docs/evidence/*.md file at $sha7"; return 0; fi
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$f" in *[!A-Za-z0-9._/-]*) _lanes_ev_set "$d" closed "evidence files unreadable: a file name outside A-Z a-z 0-9 . _ - in docs/evidence/"; return 0 ;; esac
    i=$((i + 1)); : > "$d/f.$i"
    "$LANES_GH" api -H 'Accept: application/vnd.github.raw' "repos/$slug/contents/$f?ref=$sha" > "$d/f.$i" 2>/dev/null </dev/null || { _lanes_ev_set "$d" closed "evidence files unreadable: $f at $sha7"; return 0; }   # ev-read: content
    _lanes_ev_parse "$d/f.$i" "$f" "$(awk -F'\t' -v p="$f" '$1 == p { print $2; exit }' "$d/ctype" 2>/dev/null)" >> "$d/decl" 2>/dev/null || { _lanes_ev_set "$d" closed "evidence files unreadable: $f could not be parsed"; return 0; }
  done < "$d/cand"
  _lanes_ev_set "$d" ok ""
  return 0
}

# _lanes_ev_step <evdir> <pr> <n> <item-stem> — ONE line `<PASS|FAIL|NOT-RUN><TAB><text>` for Validation
# step <n> of the item whose file stem is <item-stem>, loading the cache on first use. PASS text: `declared
# PASS with fenced output in <path>`; FAIL / NOT-RUN texts name the file (or the reason no file counts),
# every NOT-RUN one ending in the remedy. Only this item's lines count (the item scope above).
_lanes_ev_step() {
  local d="$1" pr="$2" n="$3" stem="${4:-}" st why fix fscan lab add oth
  [ -s "$d/state" ] || _lanes_ev_load "$d" "$pr"
  fix=" — add \`Verdict: PASS for ${stem:-<item-stem>} Validation $n\` and the fenced output to the step's docs/evidence/ or <pkg>/docs/evidence/ file in this PR"
  IFS="$(printf '\t')" read -r st why < "$d/state" 2>/dev/null || st=""
  case "$st" in
    ok) ;;
    none) printf 'NOT-RUN\t%s%s\n' "$why" "$fix"; return 0 ;;
    closed) printf 'NOT-RUN\t%s%s\n' "$why" "$fix"; return 0 ;;
    *) printf 'NOT-RUN\t%s%s\n' "evidence files unreadable: no scratch dir" "$fix"; return 0 ;;
  esac
  # A declared verdict is the file's statement: the FAIL scan of its output (the PR-body rule) is on by
  # default and switched off here — output words never decide a declared step.
  fscan=1
  fscan=0   # ev-exempt: declared verdict outranks output words
  # The item scope, one switch per rule (each off by default, so removing its line removes the rule).
  lab=0; add=0; oth=0
  lab=1   # ev-label: item match
  add=1   # ev-added: unlabelled only in an ADDED file
  oth=1   # ev-other: another item's line ignored
  awk -F'\t' -v n="$n" -v fscan="$fscan" -v pp="$_LANES_EV_PASS" -v fix="$fix" -v stem="$stem" -v lab="$lab" -v add="$add" -v oth="$oth" '
    $1 == "-" { nd = nd (nd == "" ? "" : ", ") $3 ": no declared verdict line"; next }
    $1 + 0 != n + 0 { next }
    $6 != "" { l = $6; sub(/^\.\//, "", l); sub(/\.md$/, "", l); sub(/.*\//, "", l)
               if (!(lab && stem != "" && l == stem) && oth) next }
    $6 == "" && add && $7 != "ADDED" { if (!(($3) in nu)) { nu[$3] = 1; nd = nd (nd == "" ? "" : ", ") $3 ": unlabelled verdict in a file this PR does not add — name the item" }; next }
    { if ($2 == "PASS") { if (!$4) { r = 2; t = $3 ": declared but no output" fix }
                          else if (fscan && $5) { r = 3; t = $3 ": fenced output shows FAIL" }
                          else { r = 1; t = pp $3 } }
      else if ($2 == "FAIL") { r = 3; t = $3 ": declared FAIL" }
      else { r = 2; t = $3 ": declared NOT-RUN" fix }
      if (r > w) { w = r; wt = t } }
    END { if (w == 3) print "FAIL\t" wt
          else if (w == 2) print "NOT-RUN\t" wt
          else if (w == 1) print "PASS\t" wt
          else print "NOT-RUN\tno changed docs/evidence/ file declares Validation " n (nd == "" ? "" : " (" nd ")") fix }' "$d/decl"
}
