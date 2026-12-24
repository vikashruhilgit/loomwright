#!/usr/bin/env bash
# check-workflow-pins.sh — CI gate: every GitHub Action our workflows run is pinned to a commit.
#
# WHY: a tag (`@v7`) or branch (`@main`) is a pointer its owner can move to other code at any time,
# and these workflows run with the Claude OAuth token and the API key in reach. A 40-hex commit SHA
# cannot be moved. The `# v<version>` comment beside it says which release the SHA is, so a reader
# (and a later bump) does not have to look the SHA up.
#
# RULE: every `uses:` value in a workflow file (FILES SCANNED below) is one of
#   - `owner/repo[/path]@<40 lowercase hex>` followed by a `# v<version>` comment;
#   - a local action or reusable workflow, `./…`;
#   - `docker://<image>@sha256:<64 lowercase hex>` (a digest, not a tag).
# Anything else fails, naming `<file>:<line>: <action ref>` and why: a tag or branch pin, a short or
# non-hex SHA, a SHA with no `# v<version>` comment, a docker ref with no digest.
#
# FAILS CLOSED (exit 1, naming every offender and the cause), never passes silently, on: a workflow
# file it cannot read (missing, unreadable or binary); a `uses:` value it cannot parse (empty, no
# `@ref`, unbalanced quote, text after the value); a file listing (git ls-files or find) that fails;
# and zero workflow files under --root (a 0-file run of a fail-closed gate is a false green).
#
# FILES SCANNED: every file or symlink under .github/workflows, subdirectories included, whose name
# ends in .yml or .yaml in any letter case — whatever bytes the name holds (newline, tab, quote,
# backslash, non-ASCII). Anything else under the directory is not a workflow and is not counted.
#
# KEY SPELLINGS: the `uses` key is recognised bare, single- or double-quoted, and with blanks before
# its colon (`uses :`, `"uses":`, `'uses':`). A `uses` key inside a flow collection — right after a
# `[`, `{` or `,`, in any of those spellings, with or without blanks, a `? ` complex-key marker, or a
# `!tag` / `&anchor` before it (so the JSON form `["uses": "…"]` too) — fails as cannot parse: write
# the step as a block mapping instead.
#
# LIMIT (accepted): a line scan, not a YAML parser. A `uses:`-shaped line inside a `run: |` block is
# judged as a step reference, a `[`/`{`/`,`-led `uses:` in a run: value or a trailing comment fails
# as a flow collection, and a `uses:` whose value sits on the next line fails as empty. Outside a flow
# collection, a YAML complex key (`? uses`) or a tag or anchor before the key is not recognised. A
# flow collection spread over several lines is judged line by line: a `uses:` that starts its line is
# judged as a block key, so a trailing `,` `]` or `}` fails it. Composite actions outside
# .github/workflows/ are not scanned.
#
# usage: check-workflow-pins.sh [--root DIR]   (default: the repo root this script lives in)
# Self-test: scripts/test-check-workflow-pins.sh (offline fixtures, plus controls on the real tree).
# Portability: bash 3.2 safe (macOS) + Linux CI (mawk): no GNU-only flags, no mapfile, no sed -i, no
# regex interval `{n}` in awk (lengths are tested with length()).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ "${1:-}" = "--root" ]; then
  [ "$#" -ge 2 ] || { echo "check-workflow-pins: --root needs a value" >&2; exit 2; }
  ROOT="$2"; shift 2
fi
[ "$#" -eq 0 ] || { echo "check-workflow-pins: unknown argument '$1' (usage: check-workflow-pins.sh [--root DIR])" >&2; exit 2; }
cd "$ROOT" || { echo "check-workflow-pins: cannot enter $ROOT" >&2; exit 1; }

WF=.github/workflows
# A file list from git when ROOT is a checkout (tracked + untracked-not-ignored), else from find (the
# self-test's plain fixture trees). find lists symlinks too, so a dangling one is reported missing.
# The list is NUL-delimited and unquoted (core.quotePath=false), so a name with a newline, tab, quote,
# backslash or non-ASCII byte reaches the scan as itself: git's default C-quoting ("…\303\251….yml")
# ends in `"` and would slip past the extension filter, unscanned and uncounted. Subdirectories of
# .github/workflows are scanned too (GitHub runs only top-level files; a stricter scan drops none).
list_files() {
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    git -c core.quotePath=false ls-files -z -- "$WF" &&
      git -c core.quotePath=false ls-files -z -o --exclude-standard -- "$WF"
  elif [ -d "$WF" ]; then
    find "$WF" \( -type f -o -type l \) -print0
  fi
}
LIST="$(mktemp "${TMPDIR:-/tmp}/check-workflow-pins.XXXXXX")" || { echo "check-workflow-pins: cannot make a temp file" >&2; exit 1; }
trap 'rm -f "$LIST"' EXIT
# A listing that fails part-way would drop the files it never printed: fail closed instead.
list_files > "$LIST" || { echo "check-workflow-pins: FAIL — cannot list the workflow files under $ROOT/$WF (git ls-files or find failed)" >&2; exit 1; }

files=0; refs=0; sha=0; local_n=0; docker=0; bad=0
while IFS= read -r -d '' f; do
  [ -n "$f" ] || continue
  # The extension in any letter case: a `.YML` is scanned, never skipped as a non-workflow.
  case "$f" in *.[yY][mM][lL]|*.[yY][aA][mM][lL]) ;; *) continue ;; esac
  files=$((files + 1))
  if [ ! -e "$f" ]; then
    echo "$f: cannot read — missing (listed but not on disk, or a dangling symlink)" >&2; bad=$((bad + 1)); continue
  fi
  if [ ! -f "$f" ] || [ ! -r "$f" ]; then
    echo "$f: cannot read — unreadable (not a regular readable file)" >&2; bad=$((bad + 1)); continue
  fi
  # grep -I treats a file with NUL bytes as non-matching; the empty pattern matches any text line.
  if [ -s "$f" ] && ! env LC_ALL=C grep -Iq '' "$f" 2>/dev/null; then
    echo "$f: cannot read — binary (a workflow file must be text)" >&2; bad=$((bad + 1)); continue
  fi
  # The name goes in through the environment and the file through stdin: `awk -v` would expand a
  # backslash in the name, and an operand shaped `x=y` is an assignment, not a file.
  out="$(env LC_ALL=C F="$f" awk -v SQ="'" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
    function hex(s, n) { return length(s) == n && s ~ /^[0-9a-f]+$/ }
    function fail(msg) { printf "%s:%d: %s\n", F, NR, msg; nbad++ }
    BEGIN {
      F = ENVIRON["F"]
      # The key, bare or quoted, with optional blanks before its colon. Built as a string so the
      # single quote can come in through SQ.
      Q = "[\"" SQ "]?"
      KEY = "^[ \t]*(-[ \t]+)?" Q "uses" Q "[ \t]*:"
      # A flow-collection key: after `[`, `{` or `,` (the `[` first in the bracket, where it is literal),
      # then an optional `? ` complex-key marker and any `!tag` / `&anchor` properties.
      FLOW = "[[{,][ \t]*([?][ \t]+)?([!&][^ \t]*[ \t]+)*" Q "uses" Q "[ \t]*:"
    }
    {
      # The line-start anchor keeps a whole-line `# uses:` comment (and prose that mentions uses:)
      # out of the KEY scan: only indentation and an optional list dash may precede the key.
      if (!match($0, KEY)) {
        # A `uses` key in a flow collection cannot be judged by a line scan: fail it, never skip it.
        # Whole-line comments are skipped here only.
        if ($0 !~ /^[ \t]*#/ && match($0, FLOW)) { nrefs++; fail("cannot parse uses: key inside a flow collection ([ … ] or { … }) — write the step as a block mapping (uses: on its own line)") }
        next
      }
      k = substr($0, RSTART, RLENGTH)
      v = substr($0, RSTART + RLENGTH)
      c = substr(v, 1, 1)
      if (c != "" && c != " " && c != "\t" && c != "\r") {
        # A bare `uses:x` is a scalar, not the key; a quoted key may take its value with no blank.
        if (index(k, "\"") || index(k, SQ)) { nrefs++; fail("cannot parse uses: value " v " — no blank after a quoted key"); }
        next
      }
      nrefs++
      v = trim(v)
      if (v == "" || substr(v, 1, 1) == "#") { fail("cannot parse uses: value — it is empty (put the action ref on the uses: line)"); next }
      q = substr(v, 1, 1)
      if (q == "\"" || q == SQ) {                    # strip the surrounding quotes
        rest = substr(v, 2); p = index(rest, q)
        if (p == 0) { fail("cannot parse uses: value " v " — unbalanced quote"); next }
        ref = substr(rest, 1, p - 1); tail = trim(substr(rest, p + 1))
      } else {
        if (match(v, /[ \t]/)) { ref = substr(v, 1, RSTART - 1); tail = trim(substr(v, RSTART)) }
        else { ref = v; tail = "" }
        if (index(ref, "\"") || index(ref, SQ)) { fail("cannot parse uses: value " v " — unbalanced quote"); next }
      }
      if (tail != "" && substr(tail, 1, 1) != "#") { fail("cannot parse uses: value " v " — unexpected text after the value"); next }
      if (ref == "") { fail("cannot parse uses: value " v " — it is empty"); next }
      if (substr(ref, 1, 2) == "./") { nlocal++; next }
      if (substr(ref, 1, 9) == "docker://") {
        i = index(ref, "@sha256:")
        if (i > 10 && hex(substr(ref, i + 8), 64)) { ndocker++; next }
        fail(ref " — a docker image must be pinned to an @sha256:<64-hex> digest, not a tag")
        next
      }
      at = index(ref, "@")
      if (at == 0) { fail("cannot parse uses: value " ref " — no @ref (pin it: owner/repo@<40-hex SHA> # v<version>)"); next }
      act = substr(ref, 1, at - 1); r = substr(ref, at + 1)
      if (r == "") { fail("cannot parse uses: value " ref " — nothing after @"); next }
      if (act !~ /^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(\/[^@]*)?$/) { fail("cannot parse uses: value " ref " — not owner/repo[/path]@ref"); next }
      if (!hex(r, 40)) { fail(ref " — pinned to a tag, branch or short SHA, not a 40-hex commit SHA"); next }
      if (tail !~ /^#[ \t]*v[0-9]/) { fail(ref " — SHA pin has no `# v<version>` comment; add the release this SHA is, e.g. # v1.2.3"); next }
      nsha++
    }
    END { printf "@@counts %d %d %d %d %d\n", nrefs, nsha, nlocal, ndocker, nbad }' < "$f")"
  # The counts are END's line, so only the LAST line: an offender line carries the file name, and a
  # name holding a newline and `@@counts …` must not forge them.
  counts="$(printf '%s\n' "$out" | sed -n '$s/^@@counts //p')"
  offenders="$(printf '%s\n' "$out" | sed '$d')"
  if [ -z "$counts" ]; then
    echo "$f: cannot read — the scan produced no result" >&2; bad=$((bad + 1)); continue
  fi
  set -- $counts
  refs=$((refs + $1)); sha=$((sha + $2)); local_n=$((local_n + $3)); docker=$((docker + $4)); bad=$((bad + $5))
  [ -z "$offenders" ] || printf '%s\n' "$offenders" >&2
done < "$LIST"

if [ "$files" -eq 0 ]; then
  echo "check-workflow-pins: FAIL — found 0 workflow files (*.yml, *.yaml) under $ROOT/$WF (a gate that scans nothing proves nothing)" >&2
  exit 1
fi
if [ "$bad" -gt 0 ]; then
  {
    echo "check-workflow-pins: FAIL — $bad problem(s) above. Pin every remote action to the commit its tag points to, with the version beside it:"
    echo "  uses: owner/repo@<40-hex SHA> # v<version>   (SHA: gh api repos/<owner>/<repo>/git/ref/tags/<tag> — for an annotated tag, .object.type is 'tag': follow it with gh api repos/<owner>/<repo>/git/tags/<sha>)"
  } >&2
  exit 1
fi
echo "check-workflow-pins: PASS — $files workflow file(s), $refs uses: ref(s) checked ($sha SHA-pinned, $local_n local, $docker docker digest)"
