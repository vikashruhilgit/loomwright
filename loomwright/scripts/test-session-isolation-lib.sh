#!/usr/bin/env bash
# test-session-isolation-lib.sh — session-isolation-lib.sh is the ONE definition of the flags that start a
# detached headless session isolated from its checkout (LW_ISOLATION_FLAGS), and every launcher uses it.
#
#   1. the library sets LW_ISOLATION_FLAGS to exactly `--setting-sources user --strict-mcp-config`, and
#      sourcing it prints nothing and defines no function.
#   2. no other script under loomwright/scripts (tests and fixtures aside) writes the two flags itself on a
#      code line — a second copy is how the review and postmortem launchers drifted apart.
#   3. every launcher that starts an isolated session (dispatch-pr-postmortem.sh and dispatch-pr-review.sh
#      always; any other script once it names ISOLATION_FLAGS on a code line) sources session-isolation-lib.sh
#      and takes ISOLATION_FLAGS from LW_ISOLATION_FLAGS, never from a literal.
#   4. behaviour: the postmortem DRY_RUN line carries exactly the library's value.
#   5. mutation controls: a launcher with the flags written as a literal, a launcher whose ISOLATION_FLAGS
#      diverges from the library, and a postmortem or review launcher that stops sourcing it each turn 2 or 3 red.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="$HERE/session-isolation-lib.sh"
WANT="--setting-sources user --strict-mcp-config"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# code_lines <file> — the file's lines that are not comments (a leading `#` after optional blanks)
code_lines() { grep -vE '^[[:space:]]*#' "$1" 2>/dev/null; }

# scan <scripts dir> — prints one violation per line (rules 2 and 3); nothing when clean. Each file's code lines
# are captured ONCE and grepped from a here-string: `code_lines | grep -q` under pipefail reads false whenever
# grep -q exits before code_lines finishes writing a large file (SIGPIPE), which silently skipped a launcher.
scan() {
  local d="$1" f n c
  [ -f "$d/session-isolation-lib.sh" ] || echo "missing: $d/session-isolation-lib.sh"
  while IFS= read -r f; do
    n="${f#"$d"/}"
    case "$n" in session-isolation-lib.sh|test-*|*/test-*|fixtures/*|*/fixtures/*) continue ;; esac
    c="$(code_lines "$f")"
    if grep -qF -- "--setting-sources user --strict-mcp-config" <<<"$c"; then
      echo "literal: $n writes the isolation flags itself (source session-isolation-lib.sh instead)"
    fi
    if [ "$n" = dispatch-pr-postmortem.sh ] || [ "$n" = dispatch-pr-review.sh ] || grep -q 'ISOLATION_FLAGS' <<<"$c"; then
      grep -qE '^[^#]*\. "?\$\(dirname "\$0"\)/session-isolation-lib\.sh"?' <<<"$c" \
        || echo "unsourced: $n does not source session-isolation-lib.sh"
      grep -qE '(^|[^A-Z_])ISOLATION_FLAGS="\$\{?LW_ISOLATION_FLAGS' <<<"$c" \
        || echo "diverged: $n does not take ISOLATION_FLAGS from LW_ISOLATION_FLAGS"
      own="$(grep -E '(^|[^A-Z_])ISOLATION_FLAGS="' <<<"$c" | grep -vE 'ISOLATION_FLAGS="(\$\{?LW_ISOLATION_FLAGS[^"]*)?"' || true)"
      if [ -n "$own" ]; then
        echo "diverged: $n assigns ISOLATION_FLAGS a value of its own"
      fi
    fi
  done < <(find "$d" -name '*.sh' -type f | sort)
}

echo "== 1. the library =="
OUT1="$(env -i PATH="$PATH" bash -c '. "$1"; printf "%s\n" "$LW_ISOLATION_FLAGS"; declare -F | wc -l | tr -d " "' _ "$LIB" 2>&1)"
if [ "$OUT1" = "$WANT
0" ]; then ok "LW_ISOLATION_FLAGS is exactly '$WANT'; sourcing prints nothing and defines no function"
else no "library value or side effects wrong: '$OUT1'"; fi

echo "== 2/3. the real tree: one definition, every launcher sources it =="
V="$(scan "$HERE")"
if [ -z "$V" ]; then ok "no literal copy of the flags, and every isolated launcher takes them from the library"
else no "violations:
$V"; fi
# both drain launchers are held to rule 3 by name, and the review dispatcher really starts an isolated session
REVIEW_ISO=$(code_lines "$HERE/dispatch-pr-review.sh" | grep -c 'ISOLATION_FLAGS' || true)
if [ "$REVIEW_ISO" -gt 0 ]; then ok "dispatch-pr-review.sh names ISOLATION_FLAGS on $REVIEW_ISO code line(s): held to rule 3"
else no "dispatch-pr-review.sh names ISOLATION_FLAGS on no code line: its runner launch lost the isolation flags"; fi

echo "== 4. behaviour: the postmortem launch line carries the library's value =="
WD="$T/wd"; mkdir -p "$WD/.supervisor"
LINE4="$(cd "$WD" && LOOMWRIGHT_POSTMORTEM_DISPATCH_DRY_RUN=1 bash "$HERE/dispatch-pr-postmortem.sh" https://github.com/acme/widgets/pull/42 --decision ESCALATED 2>/dev/null)"
LIBV="$(bash -c '. "$1"; printf "%s" "$LW_ISOLATION_FLAGS"' _ "$LIB")"
if grep -qF -- " $LIBV --permission-mode " <<<"$LINE4"; then ok "DRY_RUN line carries ' $LIBV '"; else no "DRY_RUN line lacks the library value: '$LINE4'"; fi

echo "== 5. mutation controls =="
# mutant_tree <name> — a copy of the scripts dir (symlinks) with <name> replaced by a real file at $T/<tree>/<name>
mutant_tree() {
  local tree="$T/$1" e; rm -rf "$tree"; mkdir -p "$tree"
  for e in "$HERE"/*.sh; do ln -s "$e" "$tree/"; done
  rm -f "$tree/$2"; cp "$HERE/$2" "$tree/$2"
  printf '%s' "$tree"
}
M="$(mutant_tree lit dispatch-pr-postmortem.sh)"
awk '/^\. "\$\(dirname "\$0"\)\/session-isolation-lib\.sh"/ { print "ISOLATION_FLAGS=\"--setting-sources user --strict-mcp-config\""; next } { print }' \
  "$HERE/dispatch-pr-postmortem.sh" > "$M/dispatch-pr-postmortem.sh"
if cmp -s "$HERE/dispatch-pr-postmortem.sh" "$M/dispatch-pr-postmortem.sh"; then no "MUTATION (literal) not built"
else
  V="$(scan "$M")"
  if grep -q '^literal: dispatch-pr-postmortem.sh' <<<"$V" && grep -q '^unsourced: dispatch-pr-postmortem.sh' <<<"$V"; then
    ok "MUTATION: the postmortem launcher writes the flags itself ⇒ literal + unsourced"
  else no "MUTATION (literal) did not discriminate: '$V'"; fi
fi
M="$(mutant_tree div dispatch-pr-review.sh)"
printf 'ISOLATION_FLAGS="--setting-sources user"\n' >> "$M/dispatch-pr-review.sh"
V="$(scan "$M")"
if grep -q '^diverged: dispatch-pr-review.sh assigns' <<<"$V"; then
  ok "MUTATION: the review dispatcher gets an ISOLATION_FLAGS of its own ⇒ diverged"
else no "MUTATION (diverged review dispatcher) did not discriminate: '$V'"; fi
M="$(mutant_tree rsrc dispatch-pr-review.sh)"
grep -v 'session-isolation-lib\.sh" 2>/dev/null && ISOLATION_FLAGS=' "$HERE/dispatch-pr-review.sh" > "$M/dispatch-pr-review.sh"
V="$(scan "$M")"
if cmp -s "$HERE/dispatch-pr-review.sh" "$M/dispatch-pr-review.sh"; then no "MUTATION (review unsourced) not built"
elif grep -q '^unsourced: dispatch-pr-review.sh' <<<"$V" && grep -q '^diverged: dispatch-pr-review.sh does not take' <<<"$V"; then
  ok "MUTATION: the review dispatcher stops sourcing the library ⇒ unsourced + diverged"
else no "MUTATION (review unsourced) did not discriminate: '$V'"; fi
M="$(mutant_tree src dispatch-pr-postmortem.sh)"
grep -v 'session-isolation-lib\.sh" 2>/dev/null && ISOLATION_FLAGS=' "$HERE/dispatch-pr-postmortem.sh" > "$M/dispatch-pr-postmortem.sh"
V="$(scan "$M")"
if grep -q '^unsourced: dispatch-pr-postmortem.sh' <<<"$V"; then ok "MUTATION: the postmortem launcher stops sourcing the library ⇒ unsourced"
else no "MUTATION (unsourced) did not discriminate: '$V'"; fi

echo
echo "test-session-isolation-lib: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
