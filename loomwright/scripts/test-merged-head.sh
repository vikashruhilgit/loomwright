#!/usr/bin/env bash
# test-merged-head.sh — merged-head.sh's one answer: does a merged PR's head contain a local tip? Real git repos and a
# stub gh in mktemp; nothing reaches GitHub. Also pins that its two callers keep no copy of the check.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=merged-head.sh disable=SC1091
. "$HERE/merged-head.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — got '$2', want '$3'"; fi; }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
PR="https://github.com/o/r/pull/7"
c() { git -C "$1" commit -q --allow-empty -m "$2"; git -C "$1" rev-parse HEAD; }
# A = the tip pushed; M = "Update branch" of A, only at the origin's refs/pull/7/head; X = another PR's head (8)
git init -q --bare "$T/o.git"; git init -q "$T/w"; git -C "$T/w" symbolic-ref HEAD refs/heads/main; git -C "$T/w" remote add origin "$T/o.git"
B="$(c "$T/w" base)"; git -C "$T/w" push -q origin main
git -C "$T/w" checkout -q -b f; A="$(c "$T/w" a)"; git -C "$T/w" push -q origin f
git clone -q "$T/o.git" "$T/lane" 2>/dev/null; git -C "$T/lane" checkout -q f
git -C "$T/w" checkout -q main; c "$T/w" moved >/dev/null; git -C "$T/w" checkout -q f
git -C "$T/w" merge -q --no-ff -m "Update branch" main; M="$(git -C "$T/w" rev-parse HEAD)"
git -C "$T/w" push -q origin "$M:refs/pull/7/head" "main:refs/pull/8/head"
cat > "$T/gh" <<'G'
#!/usr/bin/env bash
echo "$*" >> "$GH_LOG"; [ -n "${GH_JSON:-}" ] || exit 1; printf '%s\n' "$GH_JSON"
G
chmod +x "$T/gh"; export GH_LOG="$T/gh.log"; : > "$GH_LOG"
n=0
fresh() { n=$((n+1)); D="$T/l$n"; cp -R "$T/lane" "$D"; }
j() { merged_head_judge "$D" "$1" "$2" "${3:-$PR}" "$T/gh"; printf '%s/%s' "$MH_STATE" "$MH_BY"; }
cj() { printf '{"status":"x","ahead_by":%s,"base_commit":{"sha":"%s"},"merge_base_commit":{"sha":"%s"}}' "$1" "$2" "$3"; }

echo "== git answers, after the fetch when the clone lacks the head =="
fresh; git -C "$D" cat-file -e "$M^{commit}" 2>/dev/null && no "fixture: the lane holds M already"
r0="$(git -C "$D" for-each-ref)"
check "Update branch: the tip is contained" "$(j "$A" "$M")" contained/git
check "… the fetch moved and added no ref" "$(git -C "$D" for-each-ref)" "$r0"
check "the tip is the merged head itself" "$(j "$A" "$A")" contained/git
fresh; U="$(c "$D" unpushed)"
check "an unpushed commit is left out" "$(j "$U" "$M")" left/git
fresh; git -C "$D" fetch -q origin refs/pull/8/head; git -C "$D" merge -q --no-ff -m "own merge" FETCH_HEAD
check "the lane's own unpushed merge of main is left out (L11)" "$(j "$(git -C "$D" rev-parse HEAD)" "$M")" left/git
check "gh was never asked while git could answer" "$(grep -c . "$GH_LOG" | tr -d ' ')" 0

echo "== the fetch cannot bring the head in: GitHub's compare, else unknown =="
no_fetch() { fresh; git -C "$D" remote set-url origin "$T/nowhere.git"; }
no_fetch
check "compare: behind, the tip the merge base ⇒ contained" "$(GH_JSON="$(cj 0 "$M" "$A")" j "$A" "$M")" contained/compare
check "… asked as <merged head>...<tip> of the PR's repo" "$(tail -1 "$GH_LOG")" "api repos/o/r/compare/$M...$A"
check "compare: commits ahead ⇒ left" "$(GH_JSON="$(cj 2 "$M" "$B")" j "$A" "$M")" left/compare
check "gh fails (a 404 for a tip GitHub never saw) ⇒ unknown" "$(j "$A" "$M")" unknown/
check "an answer about another merged head ⇒ unknown" "$(GH_JSON="$(cj 0 "$B" "$A")" j "$A" "$M")" unknown/
check "nothing ahead but another merge base ⇒ unknown" "$(GH_JSON="$(cj 0 "$M" "$B")" j "$A" "$M")" unknown/
check "no ahead_by ⇒ unknown" "$(GH_JSON="$(cj null "$M" "$A")" j "$A" "$M")" unknown/
check "not JSON ⇒ unknown" "$(GH_JSON='rate limited' j "$A" "$M")" unknown/
fresh
check "another repository's PR 7 / a wrong ref proves nothing" "$(j "$A" "$M" https://github.com/o/r/pull/8)" unknown/

echo "== malformed input is never contained =="
fresh; : > "$GH_LOG"
for bad in "" HEAD "${M:0:12}" "--upload-pack=x"; do check "merged head '$bad' ⇒ unknown" "$(GH_JSON="$(cj 0 "$bad" "$A")" j "$A" "$bad")" unknown/; done
check "an empty tip ⇒ unknown" "$(j "" "$M")" unknown/
check "a PR url with no number: no fetch, no compare ⇒ unknown" "$(j "$A" "$M" "https://github.com/o/r/pull/x")" unknown/
check "… gh never called" "$(grep -c . "$GH_LOG" | tr -d ' ')" 0

echo "== one copy =="
for f in automate-trail.d/closeout-settle.sh automate-lanes.d/handmerge.sh; do
  if grep -q 'merged_head_judge "' "$HERE/$f" && ! grep -qE 'refs/pull/[^ ]*head" *>|api "repos/.*compare' < <(grep -v '^[[:space:]]*#' "$HERE/$f"); then
    ok "$f reads merged-head.sh and keeps no fetch or compare of its own"
  else no "$f does not read merged-head.sh, or keeps its own copy"; fi
done
echo; echo "test-merged-head: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
