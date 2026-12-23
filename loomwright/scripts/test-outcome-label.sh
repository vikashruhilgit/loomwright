#!/usr/bin/env bash
# test-outcome-label.sh — fixture-repo self-tests for outcome-label.sh, the line-level post-merge label.
#
# Every case builds its own git repo in this test's temp dir (squash and true-merge landings, revert and
# fix commits, fixed author/committer dates, a fixed --now). Nothing reads the network or the caller's git
# config. Exit 0 = all pass, 1 = any failure.
#
# CASE INDEX (each `chk_*` function returns 0 when its expectations hold; the mutants re-run them)
#   AC1  chk_ac1_hot_commit      seven PRs, one wide fix on lines none wrote → all stayed, no cluster
#   AC2  chk_ac2_squash          a fix rewriting a squash PR's line → follow_up_fix / line_overlap
#        chk_ac2_merge           the same for a true merge whose line came from a branch commit
#        chk_ac2_insertion       a fix that only inserts beside the PR's line → stayed
#   AC3  chk_ac3_hot_files       a fix rewriting only the PR's CHANGELOG / changelog.d / plugin.json lines → stayed
#   AC4  chk_ac4_names_pr        `fix: … #7` names PR 7; `#70` and a non-fix subject do not
#   AC5  chk_ac5_revert          a body revert of the landing beats a qualifying fix; a subject revert;
#                                a revert of an in-branch version bump is not `reverted`
#        chk_ac5_other           a revert of PR 9 whose subject mentions #7 leaves PR 7 stayed (neither
#                                reverted nor names_pr); `Revert "… (#7)" (#12)` still reverts PR 7
#   AC6  chk_ac6_window          pending inside the window, stayed after it, a fix inside an open window
#   AC7  chk_ac7_rename          a rename after landing (and a rename inside the fix) is followed
#   AC8  chk_ac8_unknown         ambiguous_landing, landing_not_found, shallow_history, landing_not_on_base,
#                                base_unresolved, git_unavailable; --merge-sha resolves the ambiguity
#        chk_ac8_rebase          --merge-sha on a rebase merge's last commit → landing_unclaimed; a squash or a
#                                true merge given by --merge-sha still labels normally
#   AC9  chk_ac9_override        a path added to a copy of the ignore file stops counting
#        chk_ac9_bad_list        missing / empty-object / malformed / empty-array / bad-ERE list → unknown
#   AC10 chk_ac10_output_safety  backtick, quote, `-->` and newline in subject and path → one JSON line
#   AC11 mutants                 file-level overlap, ignore list skipped, fix-before-revert precedence,
#                                `#N` as a prefix, a missing list read as empty, an unanchored revert subject,
#                                names_pr on a revert subject, an unclaimed --merge-sha accepted — each turns a case red
#   AC12 build-loop-evidence.sh is byte-identical (pinned blob + `git diff --exit-code`)
#   CLI  usage errors exit 2, `--summary` shape, sourcing defines functions and runs nothing

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="$SCRIPT_DIR/outcome-label.sh"
IGNORE="$SCRIPT_DIR/../docs/outcome-label-ignore.json"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if "$@"; then ok "$CASE"; else no "$CASE"; fi; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT

if ! command -v jq >/dev/null 2>&1; then
  echo "test-outcome-label: jq absent on this host — the label cannot emit JSON; skipping."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$TMP"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE LOOMWRIGHT_OUTCOME_LABEL_IGNORE 2>/dev/null
D=86400
T0=1700000000

# ---------------------------------------------------------------------------- fixture helpers
mkrepo() { rm -rf "$1"; mkdir -p "$1"; git -C "$1" init -q; git -C "$1" symbolic-ref HEAD refs/heads/main; }
# cm <dir> <epoch> <subject> [<body>] — commit everything with author and committer date <epoch>
cm() {
  local d="$1" e="$2" s="$3"
  git -C "$d" add -A
  if [ $# -ge 4 ]; then
    GIT_AUTHOR_DATE="@$e +0000" GIT_COMMITTER_DATE="@$e +0000" git -C "$d" commit -q --allow-empty -m "$s" -m "$4"
  else
    GIT_AUTHOR_DATE="@$e +0000" GIT_COMMITTER_DATE="@$e +0000" git -C "$d" commit -q --allow-empty -m "$s"
  fi
}
# mergepr <dir> <epoch> <branch> <subject> — true merge of <branch> into main
mergepr() {
  git -C "$1" checkout -q main
  GIT_AUTHOR_DATE="@$2 +0000" GIT_COMMITTER_DATE="@$2 +0000" git -C "$1" merge -q --no-ff "$3" -m "$4"
}
sha() { git -C "$1" rev-parse "${2:-HEAD}"; }
lines() { printf '%s\n' "$@"; }
# lab <script> <dir> <now> [args...] — run the label CLI (base main) and print its stdout
lab() { local s="$1" d="$2" n="$3"; shift 3; bash "$s" --root "$d" --base main --now "$n" "$@" 2>/dev/null; }
# is <json-line> <jq-filter> <expected>
is() { [ "$(printf '%s\n' "$1" | jq -r "$2" 2>/dev/null)" = "$3" ]; }

# ---------------------------------------------------------------------------- fixtures
build_ac1() {
  local R="$TMP/ac1" k pj
  mkrepo "$R"
  for k in 1 2 3 4 5 6 7; do lines base1 base2 base3 >"$R/f$k.txt"; done
  lines "# Changelog" >"$R/CHANGELOG.md"
  pj="{"
  lines "$pj" "}" >"$R/plugin.json"
  cm "$R" "$T0" "init"
  for k in 1 2 3 4 5 6 7; do
    lines base1 base2 base3 "pr$k wrote this" >"$R/f$k.txt"
    lines "- pr$k entry" >>"$R/CHANGELOG.md"
    pj="$pj
  \"pr$k\": $k,"
    lines "$pj" "}" >"$R/plugin.json"
    cm "$R" $((T0 + k * 60)) "feat: pr $k (#$k)"
  done
  # one wide fix: every PR file on a line none of them wrote, plus every CHANGELOG / plugin.json line
  for k in 1 2 3 4 5 6 7; do lines "BASE1 fixed" base2 base3 "pr$k wrote this" >"$R/f$k.txt"; done
  awk '{ print toupper($0) }' "$R/CHANGELOG.md" >"$R/c.tmp" && mv "$R/c.tmp" "$R/CHANGELOG.md"
  awk '{ print $0 " " }' "$R/plugin.json" >"$R/p.tmp" && mv "$R/p.tmp" "$R/plugin.json"
  cm "$R" $((T0 + D)) "fix(all): sweep every file"
}

build_ac2_squash() {
  local R="$TMP/ac2s"
  mkrepo "$R"
  lines l1 l2 l3 l4 l5 >"$R/a.txt"; lines b1 >"$R/b.txt"
  cm "$R" "$T0" "init"
  lines l1 l2 "pr3 wrote this" l4 l5 >"$R/a.txt"
  cm "$R" $((T0 + 60)) "feat: widget (#3)"
  lines b1 b2 >"$R/b.txt"
  cm "$R" $((T0 + D / 2)) "fix: unrelated b"
  lines l1 l2 "pr3 corrected" l4 l5 >"$R/a.txt"
  cm "$R" $((T0 + 2 * D)) "fix: correct the widget line"
}

build_ac2_merge() {
  local R="$TMP/ac2m"
  mkrepo "$R"
  lines a1 a2 >"$R/a.txt"
  cm "$R" "$T0" "init"
  git -C "$R" checkout -q -b topic
  lines "branch wrote this" b2 b3 >"$R/b.txt"
  cm "$R" $((T0 + 10)) "feat: add b"
  lines a1 a2 a3 >"$R/a.txt"
  cm "$R" $((T0 + 20)) "chore: touch a"
  mergepr "$R" $((T0 + 60)) topic "Merge pull request #4 from me/topic"
  lines "branch corrected" b2 b3 >"$R/b.txt"
  cm "$R" $((T0 + D)) "fix: b first line"
}

build_ac2_insertion() {
  local R="$TMP/ac2i"
  mkrepo "$R"
  lines l1 l2 l3 >"$R/a.txt"
  cm "$R" "$T0" "init"
  lines l1 "pr6 wrote this" l3 >"$R/a.txt"
  cm "$R" $((T0 + 60)) "feat: six (#6)"
  lines l1 "pr6 wrote this" "inserted next to it" l3 >"$R/a.txt"
  cm "$R" $((T0 + D)) "fix: add a line beside six"
}

build_ac3() {
  local R="$TMP/ac3"
  mkrepo "$R"
  mkdir -p "$R/changelog.d"
  lines "# Changelog" >"$R/CHANGELOG.md"; lines "{" "}" >"$R/plugin.json"; lines s1 >"$R/src.txt"
  lines keep >"$R/changelog.d/README.md"
  cm "$R" "$T0" "init"
  lines "# Changelog" "- pr5 entry" >"$R/CHANGELOG.md"
  lines "{" "  \"pr5\": 5" "}" >"$R/plugin.json"
  lines "pr5 fragment" >"$R/changelog.d/x.md"
  lines s1 "pr5 source" >"$R/src.txt"
  cm "$R" $((T0 + 60)) "feat: five (#5)"
  lines "# Changelog" "- pr5 entry, reworded" >"$R/CHANGELOG.md"
  lines "{" "  \"pr5\": 50" "}" >"$R/plugin.json"
  lines "pr5 fragment, reworded" >"$R/changelog.d/x.md"
  cm "$R" $((T0 + D)) "fix: release notes"
}

# build_ac4 <name> <subject> — PR 7 on p7.txt, then <subject> touching only other.txt
build_ac4() {
  local R="$TMP/ac4-$1"
  mkrepo "$R"
  lines p1 >"$R/p7.txt"; lines o1 >"$R/other.txt"
  cm "$R" "$T0" "init"
  lines p1 "pr7 wrote this" >"$R/p7.txt"
  cm "$R" $((T0 + 60)) "feat: seven (#7)"
  lines o1 o2 >"$R/other.txt"
  cm "$R" $((T0 + D)) "$2"
}

build_ac5() {
  local R="$TMP/ac5" L
  mkrepo "$R"
  lines r1 r2 r3 >"$R/r.txt"
  cm "$R" "$T0" "init"
  lines r1 "pr11 wrote this" r3 >"$R/r.txt"
  cm "$R" $((T0 + 60)) "feat: r (#11)"
  L="$(sha "$R")"
  lines r1 "pr11 tuned" r3 >"$R/r.txt"
  cm "$R" $((T0 + D)) "fix: tune the r line"
  lines r1 r2 r3 >"$R/r.txt"
  cm "$R" $((T0 + 3 * D)) "chore: undo r" "This reverts commit $(printf '%s' "$L" | cut -c1-9)."
}

build_ac5_subject() {
  local R="$TMP/ac5s"
  mkrepo "$R"
  lines r1 r2 >"$R/r.txt"
  cm "$R" "$T0" "init"
  lines r1 "pr12" >"$R/r.txt"
  cm "$R" $((T0 + 60)) "feat: r (#12)"
  lines r1 r2 >"$R/r.txt"
  cm "$R" $((T0 + 2 * D)) "Revert \"feat: r (#12)\""
}

# build_ac5_other — PR 7, then PR 9 whose subject mentions #7, then a revert of PR 9's landing; on a second
# repo, GitHub's squash of a revert PR: `Revert "feat: seven (#7)" (#12)`
build_ac5_other() {
  local R="$TMP/ac5o" L9
  mkrepo "$R"
  lines p1 >"$R/p7.txt"; lines d1 >"$R/doc.txt"
  cm "$R" "$T0" "init"
  lines p1 "pr7 wrote this" >"$R/p7.txt"
  cm "$R" $((T0 + 60)) "feat: seven (#7)"
  lines d1 "the #7 option" >"$R/doc.txt"
  cm "$R" $((T0 + 120)) "docs: mention the #7 option (#9)"
  L9="$(sha "$R")"
  lines d1 >"$R/doc.txt"
  cm "$R" $((T0 + D)) "Revert \"docs: mention the #7 option (#9)\"" "This reverts commit $L9."
  R="$TMP/ac5g"
  mkrepo "$R"
  lines p1 >"$R/p7.txt"
  cm "$R" "$T0" "init"
  lines p1 "pr7 wrote this" >"$R/p7.txt"
  cm "$R" $((T0 + 60)) "feat: seven (#7)"
  lines p1 >"$R/p7.txt"
  cm "$R" $((T0 + D)) "Revert \"feat: seven (#7)\" (#12)"
}

# build_ac8_rebase — PR 14 rebase-merged as two plain commits (neither claims #14), then a fix rewriting the
# FIRST commit's line
build_ac8_rebase() {
  local R="$TMP/ac8r"
  mkrepo "$R"
  lines k1 k2 k3 >"$R/k.txt"
  cm "$R" "$T0" "init"
  lines k1 "pr14 part one" k3 >"$R/k.txt"
  cm "$R" $((T0 + 60)) "feat: part one"
  lines k1 "pr14 part one" k3 "pr14 part two" >"$R/k.txt"
  cm "$R" $((T0 + 61)) "feat: part two"
  lines k1 "pr14 part one, fixed" k3 "pr14 part two" >"$R/k.txt"
  cm "$R" $((T0 + D)) "fix: correct part one"
}

build_ac5_bump() {
  local R="$TMP/ac5b" B
  mkrepo "$R"
  lines s1 >"$R/s.txt"; lines "1.0.0" >"$R/VERSION"; lines u1 >"$R/u.txt"
  cm "$R" "$T0" "init"
  git -C "$R" checkout -q -b topic
  lines s1 "pr13 wrote this" >"$R/s.txt"
  cm "$R" $((T0 + 10)) "feat: s"
  lines "1.1.0" >"$R/VERSION"
  cm "$R" $((T0 + 20)) "chore: bump version"
  B="$(sha "$R")"
  lines "1.0.0" >"$R/VERSION"
  cm "$R" $((T0 + 30)) "Revert \"chore: bump version\"" "This reverts commit $B."
  mergepr "$R" $((T0 + 60)) topic "Merge pull request #13 from me/topic"
  lines u1 u2 >"$R/u.txt"
  cm "$R" $((T0 + D)) "Revert \"chore: bump version\"" "This reverts commit $B."
}

# build_ac6 <name> <fix-offset-days|none> — PR 20 at T0+60, optional fix on its line
build_ac6() {
  local R="$TMP/ac6-$1"
  mkrepo "$R"
  lines w1 w2 >"$R/w.txt"
  cm "$R" "$T0" "init"
  lines w1 "pr20 wrote this" >"$R/w.txt"
  cm "$R" "$T0" "feat: window (#20)"
  if [ "$2" != none ]; then
    lines w1 "pr20 fixed" >"$R/w.txt"
    cm "$R" $((T0 + $2 * D)) "fix: window line"
  fi
}

build_ac7() {
  local R="$TMP/ac7"
  mkrepo "$R"
  lines m1 m2 m3 m4 m5 m6 >"$R/old.txt"
  cm "$R" "$T0" "init"
  lines m1 "pr21 wrote this" m3 m4 m5 m6 >"$R/old.txt"
  cm "$R" $((T0 + 60)) "feat: twenty-one (#21)"
  git -C "$R" mv old.txt new.txt
  cm "$R" $((T0 + D)) "refactor: move the file"
  lines m1 "pr21 fixed" m3 m4 m5 m6 >"$R/new.txt"
  cm "$R" $((T0 + 2 * D)) "fix: edit the moved line"
}

build_ac7_inside() {
  local R="$TMP/ac7i"
  mkrepo "$R"
  lines n1 n2 n3 n4 n5 n6 n7 n8 >"$R/m.txt"
  cm "$R" "$T0" "init"
  lines n1 "pr22 wrote this" n3 n4 n5 n6 n7 n8 >"$R/m.txt"
  cm "$R" $((T0 + 60)) "feat: twenty-two (#22)"
  git -C "$R" mv m.txt n.txt
  lines n1 "pr22 fixed" n3 n4 n5 n6 n7 n8 >"$R/n.txt"
  cm "$R" $((T0 + D)) "fix: rename and edit"
}

build_ac8() {
  local R="$TMP/ac8"
  mkrepo "$R"
  lines x >"$R/x.txt"
  cm "$R" "$T0" "init"
  lines x a >"$R/x.txt"; cm "$R" $((T0 + 60)) "feat: a (#9)"
  lines x a b >"$R/x.txt"; cm "$R" $((T0 + 120)) "feat: b (#9)"
  git -C "$R" checkout -q -b side
  lines y >"$R/y.txt"; cm "$R" $((T0 + 180)) "feat: side work"
  git -C "$R" checkout -q -b topic main
  lines z >"$R/z.txt"; cm "$R" $((T0 + 200)) "feat: branch work"
  mergepr "$R" $((T0 + 240)) topic "Merge pull request #10 from me/topic"
  git -C "$R" clone -q --depth 1 "file://$R" "$TMP/ac8-shallow" 2>/dev/null
}

build_ac10() {
  local R="$TMP/ac10" P
  P="$(printf 'we`ir"d-->\nname.txt')"
  mkrepo "$R"
  lines q1 q2 >"$R/$P"
  cm "$R" "$T0" "init"
  lines q1 "pr30 wrote this" >"$R/$P"
  cm "$R" $((T0 + 60)) "$(printf 'feat: odd `x` "q" -->\nsecond line (#30)')"
  lines q1 "pr30 fixed" >"$R/$P"
  cm "$R" $((T0 + D)) "$(printf 'fix: odd `x` "q" -->\nmore')"
}

# ---------------------------------------------------------------------------- checks (script as $1)
LATE=$((T0 + 30 * D))

chk_ac1_hot_commit() {
  local out sum
  out="$(lab "$1" "$TMP/ac1" "$LATE" 1 2 3 4 5 6 7)"
  [ "$(printf '%s\n' "$out" | jq -r 'select(.label == "stayed") | .pr' | wc -l | tr -d ' ')" = 7 ] || return 1
  sum="$(lab "$1" "$TMP/ac1" "$LATE" --summary 1 2 3 4 5 6 7)"
  is "$sum" '.clusters | length' 0 && is "$sum" '.evidence | length' 0 && is "$sum" '.labels.stayed' 7
}
chk_ac2_squash() {
  local out
  out="$(lab "$1" "$TMP/ac2s" "$LATE" 3)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap \
    && is "$out" .evidence_sha "$(sha "$TMP/ac2s")" && is "$out" .landing_sha "$(sha "$TMP/ac2s" HEAD~2)"
}
chk_ac2_merge() {
  local out
  out="$(lab "$1" "$TMP/ac2m" "$LATE" 4)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap \
    && is "$out" .evidence_sha "$(sha "$TMP/ac2m")" && is "$out" .landing_sha "$(sha "$TMP/ac2m" HEAD~1)"
}
chk_ac2_insertion() { is "$(lab "$1" "$TMP/ac2i" "$LATE" 6)" .label stayed; }
chk_ac3_hot_files() { is "$(lab "$1" "$TMP/ac3" "$LATE" 5)" .label stayed; }
chk_ac4_names_pr() {
  local out
  out="$(lab "$1" "$TMP/ac4-hit" "$LATE" 7)"
  is "$out" .label follow_up_fix && is "$out" .by names_pr && is "$out" .evidence_sha "$(sha "$TMP/ac4-hit")" || return 1
  is "$(lab "$1" "$TMP/ac4-seventy" "$LATE" 7)" .label stayed || return 1
  is "$(lab "$1" "$TMP/ac4-nonfix" "$LATE" 7)" .label stayed
}
chk_ac4_seventy() { is "$(lab "$1" "$TMP/ac4-seventy" "$LATE" 7)" .label stayed; }
chk_ac5_revert() {
  local out
  out="$(lab "$1" "$TMP/ac5" "$LATE" 11)"
  is "$out" .label reverted && is "$out" .evidence_sha "$(sha "$TMP/ac5")" && is "$out" .by null || return 1
  is "$(lab "$1" "$TMP/ac5s" "$LATE" 12)" .label reverted || return 1
  is "$(lab "$1" "$TMP/ac5b" "$LATE" 13)" .label stayed
}
chk_ac5_other() {
  local out sum
  out="$(lab "$1" "$TMP/ac5o" "$LATE" 7)"
  is "$out" .label stayed && is "$out" .evidence_sha null || return 1
  is "$(lab "$1" "$TMP/ac5o" "$LATE" 9)" .label reverted || return 1
  sum="$(lab "$1" "$TMP/ac5o" "$LATE" --summary 7 9)"
  is "$sum" '.clusters | length' 0 || return 1
  out="$(lab "$1" "$TMP/ac5g" "$LATE" 7)"
  is "$out" .label reverted && is "$out" .evidence_sha "$(sha "$TMP/ac5g")"
}
chk_ac8_rebase() {
  local out
  out="$(lab "$1" "$TMP/ac8r" "$LATE" --merge-sha "$(sha "$TMP/ac8r" HEAD~1)" 14)"
  is "$out" .label unknown && is "$out" .reason landing_unclaimed && is "$out" .landing_sha null || return 1
  out="$(lab "$1" "$TMP/ac2s" "$LATE" --merge-sha "$(sha "$TMP/ac2s" HEAD~2)" 3)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap || return 1
  out="$(lab "$1" "$TMP/ac2m" "$LATE" --merge-sha "$(sha "$TMP/ac2m" HEAD~1)" 4)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap
}
chk_ac6_window() {
  local out
  out="$(lab "$1" "$TMP/ac6-none" $((T0 + 5 * D)) 20)"
  is "$out" .label pending && is "$out" .window_end "$(jq -rn --argjson e $((T0 + 14 * D)) '$e | todate')" || return 1
  is "$(lab "$1" "$TMP/ac6-none" $((T0 + 20 * D)) 20)" .label stayed || return 1
  # a fix at day 10: not yet seen at day 5, final inside the still-open window at day 12, still at day 20
  is "$(lab "$1" "$TMP/ac6-fix" $((T0 + 5 * D)) 20)" .label pending || return 1
  is "$(lab "$1" "$TMP/ac6-fix" $((T0 + 12 * D)) 20)" .label follow_up_fix || return 1
  is "$(lab "$1" "$TMP/ac6-fix" $((T0 + 20 * D)) 20)" .label follow_up_fix || return 1
  # a fix after the window closed never counts
  is "$(lab "$1" "$TMP/ac6-late" $((T0 + 30 * D)) 20)" .label stayed
}
chk_ac7_rename() {
  local out
  out="$(lab "$1" "$TMP/ac7" "$LATE" 21)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap || return 1
  out="$(lab "$1" "$TMP/ac7i" "$LATE" 22)"
  is "$out" .label follow_up_fix && is "$out" .by line_overlap
}
chk_ac8_unknown() {
  local R="$TMP/ac8" out first
  out="$(lab "$1" "$R" "$LATE" 9)"
  is "$out" .label unknown && is "$out" .reason ambiguous_landing && is "$out" .landing_sha null || return 1
  first="$(git -C "$R" log --first-parent --format='%H %s' main | awk '/\(#9\)$/ { s = $1 } END { print s }')"
  out="$(lab "$1" "$R" "$LATE" --merge-sha "$first" 9)"
  is "$out" .label stayed && is "$out" .landing_sha "$first" || return 1
  is "$(lab "$1" "$R" "$LATE" 99)" .reason landing_not_found || return 1
  is "$(lab "$1" "$TMP/ac8-shallow" "$LATE" 10)" .reason shallow_history || return 1
  is "$(lab "$1" "$R" "$LATE" --merge-sha "$(sha "$R" side)" 10)" .reason landing_not_on_base || return 1
  is "$(lab "$1" "$R" "$LATE" --merge-sha "$(sha "$R" topic)" 10)" .reason landing_not_on_base || return 1
  is "$(lab "$1" "$R" "$LATE" --merge-sha deadbeefdeadbeef 10)" .reason landing_not_on_base || return 1
  is "$(lab "$1" "$R" "$LATE" 10)" .label stayed || return 1
  out="$(bash "$1" --root "$R" --base no-such-branch --now "$LATE" 10 2>/dev/null)"
  is "$out" .reason base_unresolved || return 1
  mkdir -p "$TMP/not-a-repo"
  is "$(lab "$1" "$TMP/not-a-repo" "$LATE" 10)" .reason git_unavailable
}
chk_ac9_override() {
  local copy="$TMP/ignore-plus-a.json"
  jq '.basenames += ["a.txt"]' "$IGNORE" >"$copy" || return 1
  is "$(LOOMWRIGHT_OUTCOME_LABEL_IGNORE="$copy" lab "$1" "$TMP/ac2s" "$LATE" 3)" .label stayed || return 1
  # the shipped list still counts a.txt
  is "$(LOOMWRIGHT_OUTCOME_LABEL_IGNORE="$IGNORE" lab "$1" "$TMP/ac2s" "$LATE" 3)" .label follow_up_fix
}
# bad_list <path> — every PR of a two-PR run is unknown/ignore_list_unreadable
bad_list() {
  local out
  out="$(LOOMWRIGHT_OUTCOME_LABEL_IGNORE="$2" lab "$1" "$TMP/ac2s" "$LATE" 3 99)"
  [ "$(printf '%s\n' "$out" | jq -r 'select(.label == "unknown" and .reason == "ignore_list_unreadable") | .pr' | wc -l | tr -d ' ')" = 2 ]
}
chk_ac9_missing() { bad_list "$1" "$TMP/no-such-ignore.json"; }
chk_ac9_bad_list() {
  printf '{}\n' >"$TMP/ig-empty-object.json"
  printf '{"basenames": ["x"],\n' >"$TMP/ig-malformed.json"
  : >"$TMP/ig-empty-file.json"
  jq '.basenames = []' "$IGNORE" >"$TMP/ig-empty-array.json"
  jq '.fix_subject_ere = ""' "$IGNORE" >"$TMP/ig-empty-ere.json"
  jq '.fix_subject_ere = "(fix"' "$IGNORE" >"$TMP/ig-bad-ere.json"
  jq 'del(.path_prefixes)' "$IGNORE" >"$TMP/ig-no-prefixes.json"
  jq '.basenames = ["ok", 3]' "$IGNORE" >"$TMP/ig-non-string.json"
  local f
  for f in missing empty-object malformed empty-file empty-array empty-ere bad-ere no-prefixes non-string; do
    case "$f" in missing) chk_ac9_missing "$1" || return 1 ;; *) bad_list "$1" "$TMP/ig-$f.json" || return 1 ;; esac
  done
  return 0
}
chk_ac10_output_safety() {
  local out sum
  out="$(lab "$1" "$TMP/ac10" "$LATE" 30)"
  [ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || return 1
  [ "$(printf '%s\n' "$out" | jq -c . 2>/dev/null | wc -l | tr -d ' ')" = 1 ] || return 1
  is "$out" .label follow_up_fix && is "$out" .by line_overlap || return 1
  sum="$(lab "$1" "$TMP/ac10" "$LATE" --summary 30)"
  is "$sum" '.labels.follow_up_fix' 1
}

# ---------------------------------------------------------------------------- build fixtures
build_ac1; build_ac2_squash; build_ac2_merge; build_ac2_insertion; build_ac3
build_ac4 hit "fix: follow-up for #7"
build_ac4 seventy "fix: follow-up for #70"
build_ac4 nonfix "docs: mention #7"
build_ac5; build_ac5_subject; build_ac5_bump; build_ac5_other; build_ac8_rebase
build_ac6 none none; build_ac6 fix 10; build_ac6 late 16
build_ac7; build_ac7_inside; build_ac8; build_ac10

echo "outcome-label.sh — fixture cases"
CASE="AC1 seven PRs + one wide fix on lines none wrote: all stayed, no evidence_sha cluster"; check chk_ac1_hot_commit "$LABEL"
CASE="AC2 squash landing: fix rewrites the PR's line → follow_up_fix/line_overlap naming the fix"; check chk_ac2_squash "$LABEL"
CASE="AC2 true merge: fix rewrites a branch commit's line → follow_up_fix/line_overlap"; check chk_ac2_merge "$LABEL"
CASE="AC2 a pure insertion beside the PR's line does not count"; check chk_ac2_insertion "$LABEL"
CASE="AC3 fix rewriting only CHANGELOG.md / changelog.d / plugin.json PR lines → stayed"; check chk_ac3_hot_files "$LABEL"
CASE="AC4 fix naming #7 → names_pr; #70 and a non-fix subject do not label PR 7"; check chk_ac4_names_pr "$LABEL"
CASE="AC5 landing revert beats a qualifying fix; subject revert; in-branch bump revert is not reverted"; check chk_ac5_revert "$LABEL"
CASE="AC5 a revert of another PR whose subject mentions #7 leaves PR 7 stayed; Revert \"… (#7)\" (#12) reverts it"; check chk_ac5_other "$LABEL"
CASE="AC6 pending inside the window, stayed after, fix inside an open window is final"; check chk_ac6_window "$LABEL"
CASE="AC7 rename after landing, and rename inside the fix, are followed"; check chk_ac7_rename "$LABEL"
CASE="AC8 ambiguous / not found / shallow / not on base / base / git → unknown with its reason"; check chk_ac8_unknown "$LABEL"
CASE="AC8 --merge-sha on a rebase merge's last commit → landing_unclaimed; squash / true merge label normally"; check chk_ac8_rebase "$LABEL"
CASE="AC9 a path added to a copy of the ignore file (override) stops counting"; check chk_ac9_override "$LABEL"
CASE="AC9 missing / {} / malformed / empty / bad-ERE / non-string ignore file → every PR unknown"; check chk_ac9_bad_list "$LABEL"
CASE="AC10 backtick, quote, --> and newline in subject and path → one valid JSON line"; check chk_ac10_output_safety "$LABEL"

# ---------------------------------------------------------------------------- AC11 mutants
# mutate <name> <exact line (leading whitespace ignored)> <replacement> — write a mutant copy; fails when the
# line is not found exactly once (the anchor moved: fix this test, never let a mutant pass vacuously)
mutate() {
  local out="$TMP/mut-$1.sh" n
  FROM="$2" TO="$3" awk '{
      l = $0; sub(/^[ \t]+/, "", l)
      if (l == ENVIRON["FROM"]) { print ENVIRON["TO"]; n++ } else print
    } END { exit (n == 1) ? 0 : 3 }' "$LABEL" >"$out" || { rm -f "$out"; return 1; }
  printf '%s\n' "$out"
}
# expect_red <title> <mutant-path-or-empty> <check...> — the check must FAIL against the mutant
expect_red() {
  local title="$1" m="$2"; shift 2
  if [ -z "$m" ]; then no "AC11 mutant '$title': anchor line not found exactly once"; return; fi
  if LOOMWRIGHT_OUTCOME_LABEL_IGNORE="$IGNORE" "$1" "$m"; then no "AC11 mutant '$title' survived $1"
  else ok "AC11 mutant '$title' turns $1 red"; fi
}
echo "outcome-label.sh — AC11 mutants"
M="$(mutate file-level '_ol_blame_own "$cur" "$old" "$new"; rc=$?' 'rc=0')"
expect_red "file-level overlap in place of line overlap" "$M" chk_ac1_hot_commit
M="$(mutate no-ignore '_ol_ignored "$old" && skip=1' ':')"
expect_red "ignore list skipped" "$M" chk_ac3_hot_files
expect_red "ignore list skipped" "$M" chk_ac1_hot_commit
M="$(mutate precedence 'for _ol_k in reverted follow_up_fix; do' 'for _ol_k in follow_up_fix reverted; do')"
expect_red "follow_up_fix checked before reverted" "$M" chk_ac5_revert
M="$(mutate prefix '_ol_names_re="#${pr}([^0-9]|\$)"' '_ol_names_re="#${pr}"')"
expect_red "#N matched as a prefix" "$M" chk_ac4_seventy
M="$(mutate empty-list '[ -s "$f" ] || return 0' "[ -s \"\$f\" ] || { OL_IGNORE_OK=1; OL_FIX_ERE='^([Rr]evert|fix|Fix|hotfix)'; return 0; }")"
expect_red "a missing ignore file read as an empty list" "$M" chk_ac9_missing
M="$(mutate revert-anywhere 'elif _ol_reverts_subject "$subj" "$pr"; then' 'elif [[ $subj =~ ^[Rr]evert ]] && [[ $subj =~ $_ol_names_re ]]; then')"
expect_red "a revert subject naming #N anywhere counts as reverting the landing" "$M" chk_ac5_other
M="$(mutate names-on-revert 'if ! [[ $subj =~ ^[Rr]evert ]] && [[ $subj =~ $_ol_names_re ]]; then' 'if [[ $subj =~ $_ol_names_re ]]; then')"
expect_red "names_pr read from a revert subject" "$M" chk_ac5_other
M="$(mutate unclaimed-accepted '_ol_claims "$_ol_k" "$pr" || { _OL_LANDING=""; _OL_REASON="landing_unclaimed"; return 0; } ;;' ': ;;')"
expect_red "an unclaimed non-merge --merge-sha accepted" "$M" chk_ac8_rebase

# ---------------------------------------------------------------------------- AC12 old label untouched
echo "build-loop-evidence.sh — AC12 byte-identity"
BLE="$SCRIPT_DIR/build-loop-evidence.sh"
# The blob of build-loop-evidence.sh at the base this label was built on. Its matcher is frozen for the
# published SPIKE verdicts; if the owner ever changes it on purpose (switching it to this labeler is a
# separate item), update this pin in that change.
BLE_BLOB="a8f99d7ceb0fbe34c7f1c94c663f55bd335820ec"
if [ "$(git hash-object "$BLE" 2>/dev/null)" = "$BLE_BLOB" ]; then ok "AC12 build-loop-evidence.sh blob is the pinned base blob"
else no "AC12 build-loop-evidence.sh changed (blob $(git hash-object "$BLE" 2>/dev/null), pinned $BLE_BLOB)"; fi
TOP="$(env -u GIT_CEILING_DIRECTORIES git -C "$SCRIPT_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
if [ -n "$TOP" ]; then
  REF=""
  for r in origin/main main HEAD; do
    if env -u GIT_CEILING_DIRECTORIES git -C "$TOP" rev-parse --verify -q "$r^{commit}" >/dev/null 2>&1; then REF="$r"; break; fi
  done
  if env -u GIT_CEILING_DIRECTORIES git -C "$TOP" diff --exit-code --quiet "$REF" -- "$BLE" >/dev/null 2>&1; then
    ok "AC12 git diff --exit-code $REF -- build-loop-evidence.sh is clean"
  else
    no "AC12 build-loop-evidence.sh differs from $REF"
  fi
else
  echo "  note: not inside a git checkout — the git diff leg is skipped (the blob pin above still ran)"
fi

# ---------------------------------------------------------------------------- CLI and library surface
echo "outcome-label.sh — CLI and library"
rc_of() { bash "$LABEL" "$@" >"$TMP/cli.out" 2>/dev/null; echo $?; }
[ "$(rc_of --root "$TMP/ac2s" --now "$LATE")" = 2 ] && [ ! -s "$TMP/cli.out" ] && ok "no PR number → exit 2, empty stdout" || no "no PR number → exit 2"
[ "$(rc_of --root "$TMP/ac2s" --bogus 3)" = 2 ] && ok "unknown flag → exit 2" || no "unknown flag → exit 2"
[ "$(rc_of --root "$TMP/ac2s" --window-days 0 3)" = 2 ] && ok "--window-days 0 → exit 2" || no "--window-days 0 → exit 2"
[ "$(rc_of --root "$TMP/ac2s" --now soon 3)" = 2 ] && ok "non-numeric --now → exit 2" || no "non-numeric --now → exit 2"
[ "$(rc_of --root "$TMP/ac2s" 3x)" = 2 ] && ok "non-numeric PR → exit 2" || no "non-numeric PR → exit 2"
[ "$(rc_of --root "$TMP/ac2s" --merge-sha abc 3 4)" = 2 ] && ok "--merge-sha with two PRs → exit 2" || no "--merge-sha with two PRs → exit 2"
[ "$(rc_of --root "" 3)" = 2 ] && ok "empty --root → exit 2 (never the current directory)" || no "empty --root → exit 2"
[ "$(rc_of --root "$TMP/ac2s" 99999999999999999999)" = 2 ] && [ "$(rc_of --root "$TMP/ac2s" --now 99999999999999999999 3)" = 2 ] \
  && [ "$(rc_of --root "$TMP/ac2s" --window-days 999999 3)" = 2 ] && ok "over-long PR / --now / --window-days → exit 2 (no arithmetic wrap)" \
  || no "over-long numbers → exit 2"
OUT="$(GIT_DIR="$TMP/ac1/.git" GIT_WORK_TREE="$TMP/ac1" lab "$LABEL" "$TMP/ac2s" "$LATE" 3)"
is "$OUT" .label follow_up_fix && ok "an inherited GIT_DIR / GIT_WORK_TREE cannot redirect --root" || no "inherited GIT_DIR redirected --root"
printf '[log]\n\tshowSignature = true\n[blame]\n\tignoreRevsFile = %s\n' "$TMP/revs" >"$TMP/user.gitconfig"
sha "$TMP/ac2s" HEAD~2 >"$TMP/revs"   # the landing: honouring this file would move its line to the parent
OUT="$(GIT_CONFIG_GLOBAL="$TMP/user.gitconfig" lab "$LABEL" "$TMP/ac2s" "$LATE" 3)"
is "$OUT" .label follow_up_fix && ok "a user blame.ignoreRevsFile listing the landing (plus log.showSignature) does not change the label" || no "user git config changed the label: $OUT"
OUT="$(lab "$LABEL" "$TMP/ac2s" "$LATE" --window-days 1 3)"
is "$OUT" .label stayed && ok "--window-days 1 puts the day-2 fix outside the window" || no "--window-days 1 puts the day-2 fix outside the window"
OUT="$(lab "$LABEL" "$TMP/ac2s" "$LATE" 3 99 6)"
[ "$(printf '%s\n' "$OUT" | jq -r .pr | tr '\n' ' ')" = "3 99 6 " ] \
  && [ "$(printf '%s\n' "$OUT" | jq -r 'keys_unsorted | join(",")' | sort -u)" = "pr,landing_sha,merged_at,window_end,label,by,evidence_sha,reason" ] \
  && ok "one line per PR in argument order, every line carrying the eight fields" || no "per-PR line order / field set"
SUM="$(lab "$LABEL" "$TMP/ac2s" "$LATE" --summary 3 99)"
is "$SUM" '[.total, .labels.follow_up_fix, .labels.unknown, .unknown_reasons.landing_not_found, .bad_rate, .by.line_overlap] | map(tostring) | join(" ")' "2 1 1 1 1/1 1" \
  && ok "--summary totals, reasons, by and bad_rate" || no "--summary totals, reasons, by and bad_rate"
SUM="$(lab "$LABEL" "$TMP/ac2s" "$LATE" --summary 99)"
is "$SUM" .bad_rate "n/a" && ok "--summary bad_rate is n/a with nothing scored" || no "--summary bad_rate n/a"
SUM="$(printf '%s\n' '{"pr":1,"label":"follow_up_fix","by":"line_overlap","evidence_sha":"abc","reason":null}' \
  '{"pr":2,"label":"follow_up_fix","by":"line_overlap","evidence_sha":"abc","reason":null}' \
  '{"pr":3,"label":"stayed","by":null,"evidence_sha":null,"reason":null}' | bash -c '. "$1"; ol_summarize' _ "$LABEL")"
is "$SUM" '.clusters[0] | "\(.sha) \(.count) \(.prs | join(","))"' "abc 2 1,2" \
  && ok "ol_summarize: a commit deciding two PRs is a cluster" || no "ol_summarize cluster"
SRC="$(bash -c 'set -u; before="$-"; . "$1"; type ol_label_pr ol_load_ignore ol_summarize ol_ignore_hash ol_main >/dev/null && echo defined; [ "$before" = "$-" ] && echo same-options' _ "$LABEL" 2>&1)"
[ "$SRC" = "defined
same-options" ] && ok "sourcing defines the library functions, prints nothing and changes no shell option" || no "sourcing: $SRC"
OUT="$(bash -c '. "$1"; ol_load_ignore; ol_label_pr "$2" main 14 "$3" 3' _ "$LABEL" "$TMP/ac2s" "$LATE")"
is "$OUT" .label follow_up_fix && ok "ol_label_pr from a sourcing caller" || no "ol_label_pr from a sourcing caller"
HASH="$(bash -c '. "$1"; ol_load_ignore; ol_ignore_hash' _ "$LABEL")"
[ "$HASH" = "$(git hash-object "$IGNORE")" ] && ok "ol_ignore_hash is the ignore file's blob" || no "ol_ignore_hash"
HASH="$(LOOMWRIGHT_OUTCOME_LABEL_IGNORE="$TMP/no-such.json" bash -c '. "$1"; ol_load_ignore; ol_ignore_hash' _ "$LABEL")"
[ -z "$HASH" ] && ok "ol_ignore_hash is empty for an unreadable list" || no "ol_ignore_hash on an unreadable list"
NOJQ="$TMP/nojq-bin"; mkdir -p "$NOJQ"
for b in git bash awk cut tr grep head date mktemp rm dirname; do
  p="$(command -v "$b" 2>/dev/null)" && ln -s "$p" "$NOJQ/$b"
done
OUT="$(PATH="$NOJQ" bash "$LABEL" --root "$TMP/ac2s" 3 2>"$TMP/nojq.err")"; RC=$?
[ "$RC" = 0 ] && [ -z "$OUT" ] && grep -F "jq not found" "$TMP/nojq.err" >/dev/null && ok "jq missing → one stderr line, empty stdout, exit 0" || no "jq missing"

echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
