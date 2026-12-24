#!/usr/bin/env bash
# test-check-workflow-pins.sh — offline self-test for check-workflow-pins.sh.
#
# Fixture trees in a temp dir assert the gate's discrimination, fail-CLOSED, one fact per case. A green
# case also asserts how many uses: refs the gate checked, so a green that comes from skipping the line
# cannot pass. The controls copy the real workflows, put one real pin back to its tag (or strip one real
# version comment), and require the gate to fire on exactly that file and line, so a green run on the
# real tree means something.
#
# Portability: bash 3.2 safe (macOS) + Linux CI. No sed -i, no mapfile, offline.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"
set -uo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd)"
GATE="$script_dir/check-workflow-pins.sh"
REPO="$(cd "$script_dir/.." && pwd)"
T="$(mktemp -d)"; trap 'chmod -R u+rwx "$T" 2>/dev/null; rm -rf "$T"' EXIT
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  PASS: $1"; }
no() { fail=$((fail + 1)); echo "  FAIL: $1"; }

SHA=3d3c42e5aac5ba805825da76410c181273ba90b1
DIGEST=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
WFILE=.github/workflows/w.yml
# tree <step line> — a fixture tree (no .git) with one workflow whose line 6 is <step line>.
tree() {
  # A fresh dir per call from mktemp: tree runs in a command substitution, so a counter would not persist.
  local d; d="$(mktemp -d "$T/t.XXXXXX")"; mkdir -p "$d/.github/workflows"
  printf 'on: push\njobs:\n  j:\n    runs-on: ubuntu-latest\n    steps:\n%s\n' "$1" > "$d/$WFILE"
  printf '%s' "$d"
}
# green <label> <step line> <refs checked> — the gate passes and says it checked <refs checked> refs.
green() {
  local d out; d="$(tree "$2")"
  if ! out="$(bash "$GATE" --root "$d" 2>&1)"; then no "$1 — gate fired: $out"
  else case "$out" in *", $3 uses: ref(s) checked"*) ok "$1" ;; *) no "$1 — expected $3 ref(s) checked: $out" ;; esac; fi
}
# red <label> <step line> <needle> — the gate fails, names w.yml line 6, and prints <needle>.
red() {
  local d out; d="$(tree "$2")"
  if out="$(bash "$GATE" --root "$d" 2>&1)"; then no "$1 — gate stayed green"
  else case "$out" in
    *"$WFILE:6: "*"$3"*) ok "$1" ;;
    *) no "$1 — expected '$WFILE:6: …$3': $out" ;;
  esac; fi
}

echo "== pins that fire"
red 'a tag pin'                    '      - uses: actions/checkout@v7'           'actions/checkout@v7 — pinned to a tag'
red 'a branch pin'                 '      - uses: actions/checkout@main'         'actions/checkout@main — pinned to a tag'
red 'a reusable workflow on a tag' '    uses: o/r/.github/workflows/x.yml@v1'    'o/r/.github/workflows/x.yml@v1 — pinned to a tag'
red 'a SHA pin with no comment'    "      - uses: actions/checkout@$SHA"         'has no `# v<version>` comment'
red 'a SHA pin with a non-version comment' "      - uses: actions/checkout@$SHA # pinned" 'has no `# v<version>` comment'
red 'a short SHA'                  '      - uses: actions/checkout@3d3c42e # v7.0.1' 'not a 40-hex commit SHA'
red 'a 40-char non-hex ref'        '      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90bg # v7.0.1' 'not a 40-hex commit SHA'
red 'a 41-hex ref'                 "      - uses: actions/checkout@${SHA}0 # v7.0.1" 'not a 40-hex commit SHA'
red 'a docker tag'                 '      - uses: docker://alpine:3.20'          'must be pinned to an @sha256:<64-hex> digest'
red 'a docker short digest'        '      - uses: docker://alpine@sha256:0123abcd' 'must be pinned to an @sha256:<64-hex> digest'

echo "== other spellings of the uses key fire"
red 'a tag pin under uses with a blank before the colon' '      - uses : actions/checkout@v7' 'actions/checkout@v7 — pinned to a tag'
red 'a tag pin under a double-quoted uses key' '      - "uses": actions/checkout@v7'     'actions/checkout@v7 — pinned to a tag'
red 'a tag pin under a single-quoted uses key' "      - 'uses': actions/checkout@v7"     'actions/checkout@v7 — pinned to a tag'
red 'a uses key in a flow mapping'             '      - { uses: actions/checkout@v7 }'   'inside a flow collection'
red 'a uses key after a comma in a flow mapping' '      - { name: x, uses: actions/checkout@v7 }' 'inside a flow collection'
red 'a uses key in a flow sequence'            '    steps: [uses: actions/checkout@v7]'  'inside a flow collection'
red 'a uses key after a blank in a flow sequence' '    steps: [ uses: actions/checkout@v7 ]' 'inside a flow collection'
red 'a double-quoted uses key in a flow sequence (JSON form)' '    "steps": ["uses": "actions/checkout@v7"]' 'inside a flow collection'
red 'a single-quoted uses key in a flow sequence' "    steps: ['uses': actions/checkout@v7]" 'inside a flow collection'
red 'a quoted uses key with no blank in a flow mapping' '      - {"uses":"actions/checkout@v7"}' 'inside a flow collection'
red 'a uses key with a blank before its colon in a flow mapping' '      - { uses : actions/checkout@v7 }' 'inside a flow collection'
red 'a complex-key uses in a flow mapping'     '      - { ? uses : actions/checkout@v7 }' 'inside a flow collection'
red 'a tagged uses key in a flow mapping'      '      - { !!str uses: actions/checkout@v7 }' 'inside a flow collection'
red 'an anchored uses key in a flow sequence'  '    steps: [&a uses: actions/checkout@v7]' 'inside a flow collection'
red 'a uses key in a flow mapping nested in a flow sequence' '    steps: [{uses: actions/checkout@v7}]' 'inside a flow collection'
red 'a multi-line flow sequence: a uses line closing it' '      uses: actions/checkout@v7]' 'actions/checkout@v7] — pinned to a tag'
red 'a quoted uses key with no blank before its value' '      - "uses":actions/checkout@v7' 'no blank after a quoted key'

echo "== refs that pass"
green 'a SHA pin with a version comment'  "      - uses: actions/checkout@$SHA # v7.0.1"   1
green 'a SHA pin under a name: key'       "$(printf '      - name: x\n        uses: actions/checkout@%s # v7.0.1' "$SHA")" 1
green 'a SHA pin of a path action'        "      - uses: o/r/sub/dir@$SHA # v2"            1
green 'a local action'                    '      - uses: ./.github/actions/local'          1
green 'a docker digest'                   "      - uses: docker://alpine@sha256:$DIGEST"   1
green 'a double-quoted value'             "      - uses: \"actions/checkout@$SHA\" # v1"    1
green "a single-quoted value"             "      - uses: 'actions/checkout@$SHA' # v1"      1
green 'a SHA pin under a double-quoted uses key' "      - \"uses\": actions/checkout@$SHA # v1" 1
green 'a commented-out uses: line is ignored' '      # uses: actions/checkout@v1'          0
green 'prose naming uses: is ignored'     '      - run: echo "uses: actions/checkout@v1"'  0
green 'a uses:x scalar is not the key'    '      - uses:actions/checkout@v1'               0

echo "== values it cannot parse fail closed"
red 'an empty value'           '      - uses:'                          'it is empty'
red 'a comment-only value'     '      - uses: # v1'                     'it is empty'
red 'no @ref'                  '      - uses: actions/checkout'         'no @ref'
red 'nothing after @'          '      - uses: actions/checkout@'        'nothing after @'
red 'an unbalanced quote'      "      - uses: \"actions/checkout@$SHA # v1" 'unbalanced quote'
red 'text after the value'     "      - uses: actions/checkout@$SHA extra" 'unexpected text after the value'

echo "== files it cannot read fail closed"
# unreadable <label> <setup> <needle> — a tree with one passing workflow plus one bad file made by <setup>.
unreadable() {
  local d out; d="$(tree "      - uses: actions/checkout@$SHA # v7.0.1")"
  ( cd "$d/.github/workflows" && eval "$2" )
  if out="$(bash "$GATE" --root "$d" 2>&1)"; then no "$1 — gate stayed green"
  else case "$out" in *".github/workflows/bad.yml: cannot read — $3"*) ok "$1" ;; *) no "$1 — cause not named: $out" ;; esac; fi
}
unreadable 'a missing file (dangling symlink)' 'ln -s no-such-file.yml bad.yml' 'missing'
unreadable 'a binary file'                     "printf 'on: push\\000\\001\\n' > bad.yml" 'binary'
d="$T/perm"; mkdir -p "$d"; : > "$d/probe"; chmod 000 "$d/probe"
if [ -r "$d/probe" ]; then
  echo "  SKIP: an unreadable file — this user reads mode-000 files (root); missing and binary still cover the cause"
else
  unreadable 'an unreadable file (mode 000)' "printf 'on: push\\n' > bad.yml; chmod 000 bad.yml" 'unreadable'
fi
# A listing that fails part-way (find cannot descend into a mode-000 subdir of a plain tree) is red,
# never a green over the files it did print. Root descends anyway, so the case is skipped there.
d="$T/perm"; mkdir -p "$d/dir"; chmod 000 "$d/dir"
if ls "$d/dir" >/dev/null 2>&1; then
  chmod 755 "$d/dir"
  echo "  SKIP: a listing that fails — this user lists mode-000 dirs (root)"
else
  chmod 755 "$d/dir"
  d="$(tree "      - uses: actions/checkout@$SHA # v7.0.1")"; mkdir "$d/.github/workflows/sub"; chmod 000 "$d/.github/workflows/sub"
  bash "$GATE" --root "$d" > "$T/list.out" 2>&1; rc=$?; out="$(cat "$T/list.out")"
  chmod 755 "$d/.github/workflows/sub"
  if [ "$rc" -ne 1 ]; then no "a listing that fails exits 1 — exited $rc: $out"
  else case "$out" in *"cannot list the workflow files"*) ok 'a listing that fails is red and named' ;; *) no "a listing that fails: cause not named: $out" ;; esac; fi
fi
# A scan that prints no counts line (awk failing, shimmed through PATH) is a problem, never zero refs.
shim="$T/shim"; mkdir -p "$shim"; printf '#!/bin/sh\nexit 1\n' > "$shim/awk"; chmod +x "$shim/awk"
d="$(tree "      - uses: actions/checkout@$SHA # v7.0.1")"
if out="$(PATH="$shim:$PATH" bash "$GATE" --root "$d" 2>&1)"; then no 'a scan with no result — gate stayed green'
else case "$out" in *"$WFILE: cannot read — the scan produced no result"*) ok 'a scan with no result is red and named' ;; *) no "a scan with no result: cause not named: $out" ;; esac; fi

echo "== coverage"
d="$(tree "      - uses: actions/checkout@$SHA # v7.0.1")"
printf 'jobs:\n  j:\n    steps:\n      - uses: actions/checkout@v7\n' > "$d/.github/workflows/other.yaml"
if out="$(bash "$GATE" --root "$d" 2>&1)"; then no 'a .yaml workflow is covered — gate stayed green'
else case "$out" in *".github/workflows/other.yaml:4: actions/checkout@v7"*) ok 'a .yaml workflow is covered' ;; *) no "a .yaml workflow is covered: $out" ;; esac; fi
rm -f "$d/.github/workflows/other.yaml"
printf 'uses: actions/checkout@v7\n' > "$d/.github/workflows/notes.md"
if out="$(bash "$GATE" --root "$d" 2>&1)"; then ok 'a non-workflow file is not covered'; else no "a non-workflow file is not covered: $out"; fi
d="$T/empty"; mkdir -p "$d/.github/workflows"; echo 'not a workflow' > "$d/.github/workflows/README.md"
if out="$(bash "$GATE" --root "$d" 2>&1)"; then no 'zero workflow files must not be green'
else case "$out" in *"found 0 workflow files"*) ok 'zero workflow files is red' ;; *) no "zero workflow files: cause not named: $out" ;; esac; fi
d="$T/none"; mkdir -p "$d"
if bash "$GATE" --root "$d" >/dev/null 2>&1; then no 'no .github/workflows dir must not be green'; else ok 'no .github/workflows dir is red'; fi

echo "== no file name is dropped by the listing (git checkout and plain tree)"
PINNED="      - uses: actions/checkout@$SHA # v7.0.1"
NONASCII="$(printf 'd\303\251ploy.yml')"; TABNAME="$(printf 'a\ttab.yml')"; NLNAME="$(printf 'nl\nx.yml')"
# wf <dir> <name> <step line> — write .github/workflows/<name> whose line 4 is <step line>.
wf() { mkdir -p "$(dirname "$1/.github/workflows/$2")"; printf 'jobs:\n  j:\n    steps:\n%s\n' "$3" > "$1/.github/workflows/$2"; }
# gitinit <dir> — a hermetic fixture repo: identity, signing and hooks set in the repo, never globally.
gitinit() {
  git -C "$1" init -q && git -C "$1" config user.name fixture && git -C "$1" config user.email fixture@example.invalid &&
    git -C "$1" config commit.gpgsign false && git -C "$1" config core.hooksPath /dev/null
}
gitcommit() { git -C "$1" add -A && git -C "$1" commit -q -m fixture; }
# expect_red <label> <dir> <needle>... — the gate fails and prints every <needle>.
expect_red() {
  local label="$1" d="$2" out n; shift 2
  if out="$(bash "$GATE" --root "$d" 2>&1)"; then no "$label — gate stayed green: $out"; return; fi
  for n in "$@"; do case "$out" in *"$n"*) ;; *) no "$label — did not print '$n': $out"; return ;; esac; done
  ok "$label"
}
for mode in committed untracked; do
  d="$T/git-$mode"; mkdir -p "$d"; gitinit "$d"
  wf "$d" ok.yml "$PINNED"; wf "$d" "$NONASCII" '      - uses: actions/checkout@v7'; wf "$d" "$TABNAME" '      - uses: actions/checkout@main'
  [ "$mode" = untracked ] || gitcommit "$d"
  expect_red "git checkout ($mode): a non-ASCII and a tab name are scanned, not dropped" "$d" \
    ".github/workflows/$NONASCII:4: actions/checkout@v7 — pinned to a tag" \
    ".github/workflows/$TABNAME:4: actions/checkout@main — pinned to a tag"
done
d="$T/git-green"; mkdir -p "$d"; gitinit "$d"
wf "$d" ok.yml "$PINNED"; wf "$d" "$NONASCII" "$PINNED"; wf "$d" "$TABNAME" "$PINNED"; gitcommit "$d"
if out="$(bash "$GATE" --root "$d" 2>&1)"; then
  case "$out" in *"PASS — 3 workflow file(s), 3 uses: ref(s) checked"*) ok 'git checkout: pinned odd names are green and all counted' ;;
    *) no "git checkout green: expected 3 files and 3 refs counted: $out" ;; esac
else no "git checkout green: gate fired: $out"; fi
# Each further name is a way a listed file used to be (or could be) dropped; both listing modes.
for mode in git plain; do
  d="$T/names-$mode"; mkdir -p "$d"; [ "$mode" = plain ] || gitinit "$d"
  wf "$d" ok.yml "$PINNED"; wf "$d" "$NLNAME" '      - uses: actions/checkout@v7'
  wf "$d" 'b\s.yml' '      - uses: actions/checkout@v6'; wf "$d" UP.YML '      - uses: actions/checkout@v5'
  wf "$d" sub/deep.yaml '      - uses: actions/checkout@v4'
  [ "$mode" = plain ] || gitcommit "$d"
  expect_red "$mode tree: a newline, backslash, upper-case-extension and subdirectory name are scanned" "$d" \
    ".github/workflows/$NLNAME:4: actions/checkout@v7 — pinned to a tag" \
    '.github/workflows/b\s.yml:4: actions/checkout@v6 — pinned to a tag' \
    '.github/workflows/UP.YML:4: actions/checkout@v5 — pinned to a tag' \
    '.github/workflows/sub/deep.yaml:4: actions/checkout@v4 — pinned to a tag'
done
# A name that smuggles a fake counts line into the offender output must not zero the problem count.
d="$T/forge"; mkdir -p "$d"; wf "$d" "$(printf 'f\n@@counts 0 0 0 0 0\nz.yml')" '      - uses: actions/checkout@v7'
expect_red 'a file name carrying a fake counts line cannot zero the count' "$d" 'FAIL — 1 problem(s) above'

echo "== arguments"
bash "$GATE" --root >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok '--root with no value exits 2'; else no "--root with no value exited $rc"; fi
bash "$GATE" --bogus >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 2 ]; then ok 'an unknown argument exits 2'; else no "an unknown argument exited $rc"; fi
bash "$GATE" --root "$T/no-such-dir" >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 1 ]; then ok 'a --root that does not exist exits 1'; else no "a --root that does not exist exited $rc"; fi

echo "== the real tree, and controls that it can fire"
if out="$(bash "$GATE" --root "$REPO" 2>&1)"; then ok "the real tree is green ($out)"; else no "the real tree: $out"; fi
copy="$T/real"; mkdir -p "$copy/.github"; cp -R "$REPO/.github/workflows" "$copy/.github/"
if bash "$GATE" --root "$copy" >/dev/null 2>&1; then ok 'CONTROL baseline: the copied real workflows are green'; else no 'CONTROL baseline: the copied real workflows are red'; fi
# offenders <out> — how many `<file>:<line>: ` offender lines the gate printed.
offenders() { printf '%s\n' "$1" | grep -cE '^\.github/workflows/[^:]+:[0-9]+: '; }
# stage <file> <awk rewrite of the first SHA pin> — rewrite the first SHA-pinned uses: line of the
# copied <file>; prints the rewritten line's number and new text as "N<TAB>ref", empty when none matched.
stage() {
  local src="$REPO/.github/workflows/$1" dst="$copy/.github/workflows/$1"
  env LC_ALL=C awk -v mode="$2" -v out="$T/staged" '
    !done && match($0, /@[0-9a-f]+ # v[0-9][^ ]*$/) && RLENGTH > 40 && $0 ~ /^[ \t]*(-[ \t]+)?uses: / {
      ver = substr($0, RSTART); sub(/^@[0-9a-f]+ # /, "", ver); sub(/\.[^ ]*$/, "", ver)
      if (mode == "tag") line = substr($0, 1, RSTART - 1) "@" ver
      else line = substr($0, 1, RSTART + 40)
      ref = line; sub(/^[ \t]*(-[ \t]+)?uses: /, "", ref)
      printf "%d\t%s\n", NR, ref > out; print line; done = 1; next
    }
    { print }' "$src" > "$dst"
  if cmp -s "$src" "$dst"; then : > "$T/staged"; fi
  cat "$T/staged"
}
# control <label> <file> <mode> <needle> — one real pin mutated fires on exactly that file and line.
control() {
  local staged ln ref out
  staged="$(stage "$2" "$3")"
  if [ -z "$staged" ]; then no "CONTROL could not stage $1 in $2"; return; fi
  ln="${staged%%	*}"; ref="${staged#*	}"
  if out="$(bash "$GATE" --root "$copy" 2>&1)"; then no "CONTROL $1 — gate stayed green"
  elif [ "$(offenders "$out")" != 1 ]; then no "CONTROL $1 — expected exactly one offender: $out"
  else case "$out" in
    *".github/workflows/$2:$ln: $ref — $4"*) ok "CONTROL $1 fires on exactly $2:$ln" ;;
    *) no "CONTROL $1 — did not name $2:$ln: $ref: $out" ;;
  esac; fi
  cp "$REPO/.github/workflows/$2" "$copy/.github/workflows/$2"
}
control 'a real ci.yml pin put back to its major tag' ci.yml tag 'pinned to a tag'
control 'a real claude.yml pin put back to its major tag' claude.yml tag 'pinned to a tag'
control 'a real ci.yml pin with its version comment stripped' ci.yml strip 'SHA pin has no `# v<version>` comment'

echo
echo "check-workflow-pins self-test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
