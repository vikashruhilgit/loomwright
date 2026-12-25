#!/usr/bin/env bash
# run-self-tests: early
# test-check-plain-language.sh — self-test for scripts/check-plain-language.sh.
#
# Fully offline, deterministic, macOS bash 3.2 safe. Every case builds its own throwaway git
# fixture tree under a temp dir and drives the gate with --root / --baseline / --glossary; the
# real repo is only read by the LIVE REPO, RELAY TABLE and CI WIRING cases. The method (surfaces,
# owner-text literals, machine-read exclusions, term matching, explained use) is NOT restated
# here: the gate's header and code are the one definition, and every case asserts the gate's
# verdict on fixture text. Fixture commits carry their own identity and no signing, so no case
# depends on the developer's git config or on an origin remote.
#
# Cases (by category — assertion counts are intentionally not restated in docs):
#   P.  OWNER TEXT — a term counted in a double-quoted literal, a single-quoted printf format (the
#       follow-up nudge's shape), an echo argument and after an apostrophe splice; ignored in
#       jq / awk program text, in a heredoc body, in a multi-line literal and as a shell variable;
#       a literal whose words are separated only by tab bytes counts
#   E.  EXPLAINED USE — the plain phrase and a two-word parenthetical explain (also across a
#       splice); a one-word parenthetical does not; a plural is matched; a case-sensitive term in
#       lower case is ignored; two terms in one literal count twice, one term twice counts once
#   L.  LEXER — here-strings, arithmetic shifts, quoted / escaped / dash heredoc delimiters, a
#       heredoc inside $( ) or on a continued line and a `#` inside a word never stop the scan
#       (the next owner line still counts); an unterminated heredoc, an unbalanced quote, an
#       unclosed (( )) and an unclosed delimiter quote are fail-closed ERRORs
#   M.  MACHINE-READ — a comment line, PARK:, a *_RESULT token, a literal beginning with { or [,
#       both run-file key forms, a command redirected to a file (with any `$( )` nested in it,
#       and across a continuation line) and a space-free value are ignored; a message sent to
#       stderr or to another fd (`2>`, `21>`, `101>`), or after a DIFFERENT command's redirect
#       on the same line, still counts; Python strings, comments and docstrings
#   A1. a new unexplained use exits 1 and names the file, path:line, term and plain phrase (a
#       double-quoted literal, a printf format, after a splice); A1b the base-copy filter
#   A2. below baseline prints `lower the baseline`; --write-baseline lowers the entry
#   A3. RAISE CHECK — a raised entry, a total rise, an unresolvable base (skip; ERROR under
#       require-base), the bootstrap skip (exit 0 under require-base), a malformed base baseline
#   A4. FAIL-CLOSED ERRORS — missing / malformed glossary (not JSON, empty terms, an entry without
#       plain), missing / malformed hooks.json, a hook script that does not exist, a missing
#       relay-table surface file, missing / malformed baseline, an entry above the integer cap, a
#       missing and an orphan entry, --write-baseline refusing to write on an error, a repeated
#       and a malformed relay-table row (through a test-side copy of the gate), an unreadable
#       surface file (skipped as root), the scan catch-all (a failing grep), an unknown flag
#   A5. a glossary term added while a surface already uses it unexplained turns the gate red
#   A6. a new hook script named in hooks.json is a surface at once
#   A7. LIVE REPO — the live repo passes against the committed baseline
#   A8. RELAY TABLE — every sibling session-resume.sh names on a non-comment line has a row in the
#       gate's table (read with --relay-table), and every `surface:` file exists
#   A9. CI WIRING — ci.yml fetches a dedicated base ref, sets require-base, runs both scripts
#   A10. SCORE.SH SYNC — the term ERE, the parenthetical ERE, the plain-phrase grep and ere_quote
#       are byte-identical in the gate and in the eval scorer (score.sh cannot be sourced)

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../loomwright/scripts/hermetic-test-env.sh"
set -uo pipefail
# CI runs this test inside the gate's own step, whose env sets these; every case sets its own.
unset PLAIN_LANGUAGE_BASE PLAIN_LANGUAGE_REQUIRE_BASE

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
GATE="$repo_root/scripts/check-plain-language.sh"
[ -f "$GATE" ] || { echo "FAIL: gate not found at $GATE" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq required" >&2; exit 1; }

pass=0
fail=0
check() { # check "name" expected_exit actual_exit
  if [ "$2" -eq "$3" ]; then pass=$((pass+1)); echo "ok   - $1 (exit $3)"; else
    fail=$((fail+1)); echo "FAIL - $1 (expected exit $2, got $3)"; fi
}
contains() { # contains "name" haystack needle
  case "$2" in *"$3"*) pass=$((pass+1)); echo "ok   - $1";; *) fail=$((fail+1)); echo "FAIL - $1 (missing: $3)";; esac
}
lacks() { # lacks "name" haystack needle
  case "$2" in *"$3"*) fail=$((fail+1)); echo "FAIL - $1 (unexpected: $3)";; *) pass=$((pass+1)); echo "ok   - $1";; esac
}
equals() { # equals "name" expected actual
  if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "ok   - $1 ($3)"; else
    fail=$((fail+1)); echo "FAIL - $1 (expected '$2', got '$3')"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/plain-language-test.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

BL_REL="loomwright/docs/plain-language-baseline.json"
HOOK="loomwright/scripts/fx-hook.sh"
PYHOOK="loomwright/scripts/fx-val.py"

# The fixture glossary: three terms, one case-sensitive. GL2 adds a fourth.
GL="$TMP/glossary.json"
cat > "$GL" <<'EOF'
{"schema_version": 1,
 "terms": [
  {"term": "drain", "plain": "the review-and-fix loop"},
  {"term": "READY", "plain": "ready to merge", "case_sensitive": true},
  {"term": "park", "plain": "pause and wait for you"}
 ]}
EOF
GL2="$TMP/glossary-plus.json"
jq '.terms += [{"term": "lane", "plain": "a separate copy of the repo"}]' "$GL" > "$GL2"

# mk_tree <dir> — a fixture work tree: hooks.json naming one shell and one Python hook script, and
# the three files the gate's relay table names as surfaces; no baseline, not committed.
mk_tree() {
  local d="$1"
  mkdir -p "$d/loomwright/hooks" "$d/loomwright/scripts/automate-helpers.d"
  cat > "$d/loomwright/hooks/hooks.json" <<'EOF'
{"hooks": {"SessionStart": [{"hooks": [
  {"type": "command", "command": "bash \"${PLUGIN_DIR}/scripts/fx-hook.sh\""},
  {"type": "command", "command": "python3 \"${PLUGIN_DIR}/scripts/fx-val.py\""}
]}]}}
EOF
  printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$d/$HOOK"
  printf '#!/usr/bin/env python3\nprint("plain words only")\n' > "$d/$PYHOOK"
  printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$d/loomwright/scripts/curation-status.sh"
  printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$d/loomwright/scripts/config-integrity.sh"
  printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$d/loomwright/scripts/automate-helpers.d/followup.sh"
  ( cd "$d" && git -c init.defaultBranch=main init -q . ) >/dev/null 2>&1
}
commit_all() { ( cd "$1" && git add -A && git -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m "$2" ) >/dev/null 2>&1; }
write_bl() { bash "$GATE" --root "$1" --glossary "${2:-$GL}" --write-baseline >/dev/null 2>&1; }
# set_entry <tree> <path> <json value> — edit one baseline entry in place.
set_entry() {
  jq --arg p "$2" --argjson v "$3" '.files[$p] = $v' "$1/$BL_REL" > "$1/$BL_REL.tmp" && mv "$1/$BL_REL.tmp" "$1/$BL_REL"
}
OUT=""; RC=0
RG="$GL"   # the glossary run_gate passes
run_gate() { # run_gate <tree> [VAR=value ...] — runs the gate in a clean env plus the given vars
  local t="$1"; shift
  OUT="$(env -u PLAIN_LANGUAGE_BASE -u PLAIN_LANGUAGE_REQUIRE_BASE "$@" bash "$GATE" --root "$t" --glossary "$RG" 2>&1)"; RC=$?
}
count_of() { # count_of <tree> <path> -> the gate's count for one file
  bash "$GATE" --root "$1" --glossary "$GL" --baseline "$TMP/count.json" --write-baseline >/dev/null 2>&1 || { echo "gate-error"; return; }
  jq -r --arg p "$2" '.files[$p] // "absent"' "$TMP/count.json"
}

# ---------------------------------------------------------------------------------------------
# P / E / M — the classifier, one fixture shell hook rewritten per case
P="$TMP/p"; mk_tree "$P"
cnt() { printf '#!/usr/bin/env bash\n%s\n' "$1" > "$P/$HOOK"; count_of "$P" "$HOOK"; }
pycnt() { printf '#!/usr/bin/env python3\n%s\n' "$1" > "$P/$PYHOOK"; count_of "$P" "$PYHOOK"; }

equals "P1 a term in a double-quoted literal counts"            1 "$(cnt 'echo "the drain is running now"')"
equals "P2 a term in a single-quoted printf format counts (follow-up nudge shape)" 1 \
  "$(cnt "printf 'Follow-up tasks from the drain are waiting: %s, the oldest %s days old. See them with /backlog\\n' \"\$n\" \"\$oldest\"")"
equals "P3 a term after a splice in a printf format counts"     1 "$(cnt "printf 'The plugin'\"'\"'s drain is running for %s\\n' \"\$x\"")"
equals "P3 a space-free segment after a splice joins its literal" 1 "$(cnt "printf 'Waiting on the plugin'\"'\"'drain\\n'")"
equals "P4 a term in a single-quoted echo argument counts"      1 "$(cnt "echo 'the drain is running'")"
equals "P5 a term in single-quoted jq program text is ignored"  0 "$(cnt "jq -r '.items[] | select(.name == \"the drain loop\")' \"\$f\"")"
equals "P5 a term in single-quoted awk program text is ignored" 0 "$(cnt "awk '{ print \"the drain loop\" }' \"\$f\"")"
equals "P5 a term in a printf %s argument (not the format) is ignored" 0 "$(cnt "printf '%s\\n' 'the drain is running'")"
equals "P6 a heredoc body is ignored" 0 "$(cnt "$(printf 'cat <<EOF\nthe drain is running "and the drain"\nEOF')")"
equals "P6 a multi-line single-quoted program is ignored" 0 "$(cnt "$(printf "awk '\n  { print \"the drain is running\" }\n' \"\$f\"")")"
equals "P7 a shell variable named like a term is not text" 0 "$(cnt 'echo "now $drain and ${drain:-x} here"')"
equals "P7 a printf inside \$( ) in a double-quoted literal counts" 1 "$(cnt "msg=\"Found \$(printf 'the drain is done') items\"")"
equals "P8 a literal whose words are separated only by a tab byte counts" 1 "$(cnt "$(printf 'echo "the\tdrain\tis\trunning"')")"

# L — the lexer never stops scanning early: each construct is followed by counted owner lines
equals "L1 a quoted here-string (<<<\"…\") is not a heredoc" 2 \
  "$(cnt "$(printf 'grep -q x <<<"quick check here"\necho "the drain is waiting for you"\necho "a drain again"')")"
equals "L1 a bare here-string (<<<word) is not a heredoc" 1 "$(cnt "$(printf 'read -r a b <<<word\necho "the drain is waiting"')")"
equals "L2 an arithmetic shift in \$(( )) is not a heredoc" 1 "$(cnt "$(printf 'n=$(( a<<b ))\necho "the drain is waiting"')")"
equals "L2 an arithmetic shift in a (( )) command is not a heredoc" 1 "$(cnt "$(printf '(( a<<b ))\necho "the drain is waiting"')")"
equals "L2 an arithmetic shift in \$(( )) inside a literal is not a heredoc" 1 "$(cnt 'echo "x $(( a<<b )) the drain is here"')"
equals "L3 a <<\\EOF body is skipped, the line after it counts" 1 \
  "$(cnt "$(printf 'cat <<\\EOF\nthe drain body\nEOF\necho "the drain is waiting"')")"
equals "L3 a <<-\"EOF\" body (tab-indented close) is skipped, the line after it counts" 1 \
  "$(cnt "$(printf 'cat <<-"EOF"\n\tthe drain body\n\tEOF\necho "the drain is waiting"')")"
equals "L3 a quoted delimiter with a dash is read whole" 1 \
  "$(cnt "$(printf "cat <<'JSON-END'\nthe drain body\nJSON-END\necho \"the drain is waiting\"")")"
equals "L3 a heredoc inside \$( ) is skipped, the line after it counts" 1 \
  "$(cnt "$(printf 'x=$(cat <<EOF\nthe drain body\nEOF\n)\necho "the drain is waiting"')")"
equals "L3 a heredoc on a continued line starts after the continuation" 1 \
  "$(cnt "$(printf 'cat <<EOF | sed s/a/b/ \\\n  | cat\nthe drain body\nEOF\necho "the drain is waiting"')")"
equals "L4 a # inside a word is not a comment" 1 "$(cnt 'x=a#b; echo "the drain is waiting"')"
equals "L6 a single-quoted } inside \${ } does not close it" 1 \
  "$(cnt "$(printf 'x=${y:-'"'"'}'"'"'}\necho "the drain is waiting"')")"
equals "L6 a double-quoted } inside \${ } does not close it" 2 \
  "$(cnt "$(printf 'echo "a ${x:-"}"} the drain here"\necho "the drain is waiting"')")"
equals "L6 an escaped } inside \${ } does not close it" 2 \
  "$(cnt "$(printf 'x="${7:-{\\}}"\necho "a drain here"\necho "the drain is waiting"')")"
equals "L6 a bare { inside \${ } does not open a level (bash closes at the first })" 2 \
  "$(cnt "$(printf 'echo "a ${x:-{a}b} the drain here"\necho "the drain is waiting"')")"
equals "L6 a nested \${ } opens a level (its } does not close the outer one)" 2 \
  "$(cnt "$(printf 'echo "a ${x:-${y:-q}'"'"'"'"'"'} the drain here"\necho "the drain is waiting"')")"
# L5 — a construct the scanner cannot close is an ERROR (fail closed), never a silent skip
scan_err() { # scan_err <hook body> -> the gate's output; RC set
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$P/$HOOK"
  OUT="$(bash "$GATE" --root "$P" --glossary "$GL" --baseline "$TMP/err.json" --write-baseline 2>&1)"; RC=$?
}
scan_err "$(printf 'cat <<EOF\nthe body never ends\necho "the drain is waiting"')"
check    "L5 an unterminated heredoc exits 1" 1 "$RC"
contains "L5 an unterminated heredoc is an ERROR naming the file and delimiter" "$OUT" \
  "ERROR — could not read the shell/Python structure of $HOOK (line 2: the heredoc delimiter EOF never appears on a line of its own)"
scan_err "$(printf 'echo "an unclosed quote\necho the drain')"
check    "L5 an unbalanced double quote exits 1" 1 "$RC"
contains "L5 an unbalanced quote is an ERROR naming the line" "$OUT" "(line 2: a double-quoted string never closes)"
scan_err 'n=$(( a + 1 )'
check    "L5 an unclosed arithmetic exits 1" 1 "$RC"
contains "L5 an unclosed arithmetic is an ERROR" "$OUT" "an arithmetic (( )) never closes"
scan_err "cat <<'EOF"
check    "L5 a heredoc delimiter with an unclosed quote exits 1" 1 "$RC"
contains "L5 an unclosed delimiter quote is an ERROR" "$OUT" "the quote of a heredoc delimiter does not close on its line"

equals "E1 the plain phrase explains"                           0 "$(cnt 'echo "the drain, the review-and-fix loop, is running"')"
equals "E2 a two-word parenthetical explains"                   0 "$(cnt 'echo "the drain (the review loop) is running"')"
equals "E2 a two-word parenthetical across a splice explains"   0 "$(cnt "printf 'the drain'\"'\"'s job (the review loop) runs\\n'")"
equals "E3 a one-word parenthetical does not explain"           1 "$(cnt 'echo "the drain (loop) is running"')"
equals "E4 a plural is matched"                                 1 "$(cnt 'echo "two drains are running"')"
equals "E5 a case-sensitive term in lower case is ignored"      0 "$(cnt 'echo "the change is ready to go"')"
equals "E5 control: the case-sensitive term in its own case counts" 1 "$(cnt 'echo "the PR is READY now"')"
equals "E6 a term inside a longer word is not matched"          0 "$(cnt 'echo "the drainage and the park-ride are fine"')"
equals "E7 two terms in one literal count twice"                2 "$(cnt 'echo "the drain will park soon"')"
equals "E7 one term twice in one literal counts once"           1 "$(cnt 'echo "the drain and the drain again"')"

equals "M1 a comment line is ignored"                           0 "$(cnt '# echo "the drain is running"')"
equals "M2 a literal with PARK: is ignored"                     0 "$(cnt 'echo "PARK: drain stopped here"')"
equals "M3 a literal with a *_RESULT token is ignored"          0 "$(cnt 'echo "WORKER_RESULT the drain is done"')"
equals "M4 a literal beginning with { is ignored"               0 "$(cnt "printf '{\"note\": \"the drain is done\"}\\n'")"
equals "M4 a literal beginning with [ is ignored"               0 "$(cnt 'echo "[2026] the drain is done"')"
equals "M5 a run-file key literal (- <key>: ) is ignored"       0 "$(cnt "printf -- '- base_branch: the drain %s\\n' \"\$b\"")"
equals "M5 a run-file key literal (<key>=) is ignored"          0 "$(cnt 'echo "drain_state=the drain is done"')"
equals "M6 a line redirected to a file is ignored"              0 "$(cnt 'echo "the drain is running" > "$f"')"
equals "M6 a line appended to a file is ignored"                0 "$(cnt 'echo "the drain is running" >> "$log"')"
equals "M6 a line sent to /dev/null is ignored"                 0 "$(cnt 'echo "the drain is running" >/dev/null')"
equals "M6 control: a line sent to stderr still counts"         1 "$(cnt 'echo "the drain is running" >&2')"
equals "M6 control: a 2> redirect does not move the output"     1 "$(cnt 'echo "the drain is running" 2>/dev/null')"
equals "M6 control: a 21> redirect (fd 21, not 1) does not move the output" 1 "$(cnt 'echo "the drain is running" 21>/dev/null')"
equals "M6 control: a 101> redirect (fd 101) does not move the output" 1 "$(cnt 'echo "the drain is running" 101>/dev/null')"
equals "M6 a 1> redirect is ignored"                            0 "$(cnt 'echo "the drain is running" 1>/dev/null')"
equals "M6 digits glued to a word before > leave a stdout redirect" 0 "$(cnt 'echo "the drain is running" x2>/dev/null')"
equals "M6 control: a leading 21> redirect does not move the output" 1 "$(cnt '21>/dev/null echo "the drain is running"')"
equals "M6 control: a 21> after ; does not move the output" 1 "$(cnt 'true;21>/dev/null echo "the drain is running"')"
equals "M6 control: a 2> right after a case pattern ) does not move the output" 1 \
  "$(cnt 'case $x in a)2>/dev/null echo "the drain is running";; esac')"
equals "M6 control: a 21> right after a case pattern ) does not move the output" 1 \
  "$(cnt 'case $x in a)21>/dev/null echo "the drain is running";; esac')"
equals "M6 digits glued to a \$( ) before > leave a stdout redirect" 0 "$(cnt 'echo "the drain is running" $(true)2>/dev/null')"
equals "M6 digits glued to a quote before > leave a stdout redirect" 0 "$(cnt 'echo "the drain is running"2>/dev/null')"
equals "M6 a redirect on an earlier command (|| { … }) does not hide the message" 1 \
  "$(cnt 'command -v jq >/dev/null 2>&1 || { echo "jq is needed before the drain can run"; exit 0; }')"
equals "M6 a redirect on the if condition does not hide the then message" 1 \
  "$(cnt 'if git diff --quiet >/dev/null; then echo "the drain is done"; fi')"
equals "M6 a redirect on a continuation line of the printing command is seen" 0 \
  "$(cnt "$(printf 'echo "the drain is running" \\\n  > "$f"')")"
equals "M6 a \$( ) inside a redirected command is covered by that redirect" 0 \
  "$(cnt "echo \"x \$(printf 'the drain is done') y\" > \"\$f\"")"
equals "M6 control: a redirect inside \$( ) does not hide the outer message" 1 \
  "$(cnt 'echo "x $(git diff >/dev/null) the drain is here"')"
equals "M7 a space-free value literal is ignored"               0 "$(cnt "$(printf '[ "$st" = "READY" ] && x="drain"')")"
equals "M8 a Python string counts"                              1 "$(pycnt 'msg = "the drain is running"')"
equals "M8 a single-quoted Python string counts"                1 "$(pycnt "msg = 'the drain is running'")"
equals "M8 a Python comment is ignored"                         0 "$(pycnt '# "the drain is running"')"
equals "M8 a multi-line Python docstring is ignored"            0 "$(pycnt "$(printf '"""Docs: the drain\nis running."""')")"

# ---------------------------------------------------------------------------------------------
# A1 — a new unexplained use fails and names file, path:line, term and plain phrase
A="$TMP/a1"; mk_tree "$A"; write_bl "$A"; commit_all "$A" base
A_SHA="$(git -C "$A" rev-parse HEAD)"
a1_case() { # a1_case <label> <line to append>
  git -C "$A" checkout -q -- .
  printf '%s\n' "$2" >> "$A/$HOOK"
  run_gate "$A" PLAIN_LANGUAGE_BASE="$A_SHA"
  check    "A1 $1: a new unexplained use exits 1" 1 "$RC"
  contains "A1 $1: output names the file" "$OUT" "ABOVE BASELINE: $HOOK"
  contains "A1 $1: output names path:line, term and plain phrase" "$OUT" "  $HOOK:3: drain — plain: \"the review-and-fix loop\""
}
a1_case "double-quoted literal" 'echo "the drain is running now"'
a1_case "printf format" "printf 'Follow-up tasks from the drain are waiting: %s\\n' \"\$n\""
a1_case "after a splice" "printf 'The plugin'\"'\"'s drain is running\\n'"
git -C "$A" checkout -q -- .

# A1b — the base-copy filter
B="$TMP/a1b"; mk_tree "$B"; printf 'echo "an old drain line"\n' >> "$B/$HOOK"
write_bl "$B"; commit_all "$B" base
B_SHA="$(git -C "$B" rev-parse HEAD)"
printf 'echo "a new park line"\n' >> "$B/$HOOK"
run_gate "$B" PLAIN_LANGUAGE_BASE="$B_SHA"
check    "A1b base resolves: exits 1" 1 "$RC"
contains "A1b the added use is printed" "$OUT" "  $HOOK:4: park — plain: \"pause and wait for you\""
lacks    "A1b the use the base copy already had is not printed" "$OUT" "$HOOK:3: drain"
run_gate "$B" PLAIN_LANGUAGE_BASE=refs/does-not-exist
check    "A1b no base: still exits 1" 1 "$RC"
contains "A1b no base: the output says every use is shown" "$OUT" "base unavailable — showing every use"
contains "A1b no base: the old use is printed too" "$OUT" "$HOOK:3: drain"
contains "A1b no base: the new use is printed" "$OUT" "$HOOK:4: park"

# ---------------------------------------------------------------------------------------------
# A2 — below baseline; --write-baseline lowers the entry
D="$TMP/a2"; mk_tree "$D"; printf 'echo "an old drain line"\n' >> "$D/$HOOK"
write_bl "$D"; commit_all "$D" base
equals   "A2 the base entry is 1" 1 "$(jq -r --arg p "$HOOK" '.files[$p]' "$D/$BL_REL")"
printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$D/$HOOK"
run_gate "$D"
check    "A2 a count below its entry exits 0" 0 "$RC"
contains "A2 prints lower the baseline with the file and new count" "$OUT" "lower the baseline: $HOOK 1 -> 0"
write_bl "$D"
equals   "A2 --write-baseline lowers the entry" 0 "$(jq -r --arg p "$HOOK" '.files[$p]' "$D/$BL_REL")"

# ---------------------------------------------------------------------------------------------
# A3 — raise check
E="$TMP/a3"; mk_tree "$E"; write_bl "$E"; commit_all "$E" base
E_SHA="$(git -C "$E" rev-parse HEAD)"
printf 'echo "the drain is running"\n' >> "$E/$HOOK"
set_entry "$E" "$HOOK" 1
run_gate "$E" PLAIN_LANGUAGE_BASE="$E_SHA"
check    "A3 a raised entry exits 1" 1 "$RC"
contains "A3 prints baseline rose for the entry" "$OUT" "baseline rose: $HOOK 0 -> 1"
lacks    "A3 the per-file count itself is within the raised entry" "$OUT" "ABOVE BASELINE"
git -C "$E" checkout -q -- .

# a raised entry with the total unchanged (a use moved between existing files) still fails
F="$TMP/a3r"; mk_tree "$F"; printf 'echo "the drain is running"\n' >> "$F/$HOOK"
write_bl "$F"; commit_all "$F" base
F_SHA="$(git -C "$F" rev-parse HEAD)"
printf '#!/usr/bin/env bash\necho "plain words only"\n' > "$F/$HOOK"
printf 'msg = "the drain is running"\n' >> "$F/$PYHOOK"
set_entry "$F" "$HOOK" 0
set_entry "$F" "$PYHOOK" 1
run_gate "$F" PLAIN_LANGUAGE_BASE="$F_SHA"
check    "A3 a raised entry with the total unchanged exits 1" 1 "$RC"
contains "A3 the moved use is a raised entry" "$OUT" "baseline rose: $PYHOOK 0 -> 1"
contains "A3 the total did not rise" "$OUT" "baseline total 1 -> 1"

# a total rise from a new entry (a new hook script)
printf '#!/usr/bin/env bash\necho "the drain is running"\n' > "$E/loomwright/scripts/fx-new.sh"
jq '.hooks.SessionStart[0].hooks += [{"type": "command", "command": "bash \"${PLUGIN_DIR}/scripts/fx-new.sh\""}]' \
  "$E/loomwright/hooks/hooks.json" > "$TMP/h.json" && mv "$TMP/h.json" "$E/loomwright/hooks/hooks.json"
set_entry "$E" loomwright/scripts/fx-new.sh 1
run_gate "$E" PLAIN_LANGUAGE_BASE="$E_SHA"
check    "A3 a new entry pushing the total above base exits 1" 1 "$RC"
contains "A3 prints baseline total rose" "$OUT" "baseline total rose: 0 -> 1"
lacks    "A3 a new entry is not reported as a raised entry" "$OUT" "baseline rose: loomwright/scripts/fx-new.sh"
rm -f "$E/loomwright/scripts/fx-new.sh"; git -C "$E" checkout -q -- .

# unresolvable base
run_gate "$E" PLAIN_LANGUAGE_BASE=refs/does-not-exist
check    "A3 an unresolvable base passes" 0 "$RC"
contains "A3 an unresolvable base prints raise_check: skipped" "$OUT" "raise_check: skipped (no base:"
run_gate "$E" PLAIN_LANGUAGE_BASE=refs/does-not-exist PLAIN_LANGUAGE_REQUIRE_BASE=1
check    "A3 an unresolvable base under require-base exits 1" 1 "$RC"
contains "A3 the require-base ERROR names the variable" "$OUT" "PLAIN_LANGUAGE_REQUIRE_BASE=1 demands the raise check run here"
run_gate "$E" PLAIN_LANGUAGE_REQUIRE_BASE=1
check    "A3 no origin/main and no override under require-base exits 1" 1 "$RC"
git -C "$E" update-ref refs/remotes/origin/main "$E_SHA"
run_gate "$E"
check    "A3 the default base (merge-base origin/main HEAD) resolves" 0 "$RC"
contains "A3 the default base is named" "$OUT" "raise_check: executed against merge-base origin/main HEAD"

# bootstrap: the base resolves but has no baseline file
G="$TMP/a3b"; mk_tree "$G"; commit_all "$G" base-without-baseline
G_SHA="$(git -C "$G" rev-parse HEAD)"
write_bl "$G"
run_gate "$G" PLAIN_LANGUAGE_BASE="$G_SHA" PLAIN_LANGUAGE_REQUIRE_BASE=1
check    "A3 bootstrap (no baseline at base) exits 0 under require-base" 0 "$RC"
contains "A3 bootstrap prints the bootstrap skip" "$OUT" "raise_check: skipped (no baseline at base — bootstrap)"
lacks    "A3 bootstrap is not an ERROR" "$OUT" "ERROR"

# malformed base baseline
H="$TMP/a3m"; mk_tree "$H"; mkdir -p "$H/loomwright/docs"; printf '{not json\n' > "$H/$BL_REL"; commit_all "$H" base-malformed
H_SHA="$(git -C "$H" rev-parse HEAD)"
write_bl "$H"
run_gate "$H" PLAIN_LANGUAGE_BASE="$H_SHA"
check    "A3 a malformed base baseline exits 1" 1 "$RC"
contains "A3 a malformed base baseline is an ERROR naming the base copy" "$OUT" "the base baseline ($H_SHA:$BL_REL) could not be read as JSON"

# ---------------------------------------------------------------------------------------------
# A4 — fail-closed errors
J="$TMP/a4"; mk_tree "$J"; write_bl "$J"; commit_all "$J" base
cp "$J/$BL_REL" "$TMP/a4-good.json"
restore_j() { cp "$TMP/a4-good.json" "$J/$BL_REL"; git -C "$J" checkout -q -- .; RG="$GL"; }

RG="$TMP/no-such-glossary.json"; run_gate "$J"
check    "A4 a missing glossary exits 1" 1 "$RC"
contains "A4 a missing glossary is an ERROR naming it" "$OUT" "check-plain-language: ERROR — glossary missing or unreadable"
restore_j
gbad() { printf '%s\n' "$1" > "$TMP/bad-glossary.json"; RG="$TMP/bad-glossary.json"; run_gate "$J"; }
gbad '{"terms": [ {"term": "drain"'
check    "A4 a glossary that is not JSON exits 1" 1 "$RC"
contains "A4 a malformed glossary is an ERROR" "$OUT" "check-plain-language: ERROR — glossary is malformed"
gbad '{"terms": []}'
check    "A4 a glossary with no terms exits 1" 1 "$RC"
contains "A4 an empty terms array is an ERROR" "$OUT" "check-plain-language: ERROR — glossary is malformed"
gbad '{"terms": [{"term": "drain"}]}'
check    "A4 a glossary entry without plain exits 1" 1 "$RC"
contains "A4 an entry without plain is an ERROR" "$OUT" "check-plain-language: ERROR — glossary is malformed"
restore_j

rm -f "$J/loomwright/hooks/hooks.json"; run_gate "$J"
check    "A4 a missing hooks.json exits 1" 1 "$RC"
contains "A4 a missing hooks.json is an ERROR" "$OUT" "check-plain-language: ERROR — hooks.json missing"
restore_j
printf '{"hooks": [' > "$J/loomwright/hooks/hooks.json"; run_gate "$J"
check    "A4 a malformed hooks.json exits 1" 1 "$RC"
contains "A4 a malformed hooks.json is an ERROR" "$OUT" "check-plain-language: ERROR — hooks.json is malformed"
restore_j
printf '{"hooks": {"SessionStart": [{"hooks": [{"type": "prompt", "prompt": "no script here"}]}]}}\n' > "$J/loomwright/hooks/hooks.json"
run_gate "$J"
check    "A4 a hooks.json naming no script exits 1" 1 "$RC"
contains "A4 a hooks.json naming no script is an ERROR" "$OUT" "check-plain-language: ERROR — hooks.json names no script"
restore_j
printf 'plain words\n' > "$J/loomwright/scripts/fx-notes.txt"
jq '.hooks.SessionStart[0].hooks += [{"type": "command", "command": "cat \"${PLUGIN_DIR}/scripts/fx-notes.txt\""}]' \
  "$J/loomwright/hooks/hooks.json" > "$TMP/h.json" && mv "$TMP/h.json" "$J/loomwright/hooks/hooks.json"
run_gate "$J"
check    "A4 a hook surface that is neither .sh nor .py exits 1" 1 "$RC"
contains "A4 a .txt surface is an ERROR naming it" "$OUT" "check-plain-language: ERROR — surface file is neither .sh nor .py, so it cannot be read: loomwright/scripts/fx-notes.txt"
rm -f "$J/loomwright/scripts/fx-notes.txt"
restore_j
rm -f "$J/$HOOK"; run_gate "$J"
check    "A4 a hook script that does not exist exits 1" 1 "$RC"
contains "A4 a missing hook script is an ERROR naming it" "$OUT" "check-plain-language: ERROR — surface file does not exist: $HOOK"
restore_j
rm -f "$J/loomwright/scripts/curation-status.sh"; run_gate "$J"
check    "A4 a missing relay-table surface file exits 1" 1 "$RC"
contains "A4 a missing relay-table surface is an ERROR naming it" "$OUT" "check-plain-language: ERROR — surface file does not exist: loomwright/scripts/curation-status.sh"
restore_j

rm -f "$J/$BL_REL"; run_gate "$J"
check    "A4 a missing baseline exits 1" 1 "$RC"
contains "A4 a missing baseline is an ERROR" "$OUT" "check-plain-language: ERROR — baseline file missing"
restore_j
printf '{"files": {' > "$J/$BL_REL"; run_gate "$J"
check    "A4 a malformed baseline exits 1" 1 "$RC"
contains "A4 a malformed baseline is an ERROR" "$OUT" "check-plain-language: ERROR — baseline is malformed JSON"
restore_j
for v in 1.5 '"3"' -1 null 1000000000; do
  restore_j; set_entry "$J" "$HOOK" "$v"
  run_gate "$J"; check "A4 entry value $v exits 1" 1 "$RC"
  contains "A4 entry value $v is an ERROR naming the entry" "$OUT" "ERROR — non-integer or negative baseline entry: $HOOK"
done
restore_j
jq --arg p "$HOOK" 'del(.files[$p])' "$TMP/a4-good.json" > "$J/$BL_REL"; run_gate "$J"
check    "A4 a surface file with no entry exits 1" 1 "$RC"
contains "A4 a missing entry is an ERROR naming the file" "$OUT" "ERROR — no baseline entry for surface file $HOOK"
restore_j
set_entry "$J" loomwright/scripts/gone.sh 0; run_gate "$J"
check    "A4 an orphan entry exits 1" 1 "$RC"
contains "A4 an orphan entry is an ERROR naming it" "$OUT" "ERROR — orphan baseline entry: loomwright/scripts/gone.sh"
restore_j
rm -f "$J/$HOOK"
OUTW="$(bash "$GATE" --root "$J" --glossary "$GL" --baseline "$TMP/never.json" --write-baseline 2>&1)"; RCW=$?
check    "A4 --write-baseline refuses to write on an error" 1 "$RCW"
[ ! -f "$TMP/never.json" ]; check "A4 --write-baseline left no file behind" 0 $?
restore_j

# The relay table lives in the gate's own code, so a bad row is driven through a test-side copy of
# the gate with one row added to SESSION_START_CALLS (the gate itself is never edited).
mut_gate() { # mut_gate <row> -> runs a copy of the gate with <row> as the table's first row
  local mg="$TMP/gate-mut/scripts/check-plain-language.sh"
  mkdir -p "$(dirname "$mg")"
  awk -v add="$1" -v sq="'" '!done && index($0, "SESSION_START_CALLS=" sq) == 1 { print "SESSION_START_CALLS=" sq add; sub("^SESSION_START_CALLS=" sq, ""); done = 1 } { print }' \
    "$GATE" > "$mg"
  OUT="$(env -u PLAIN_LANGUAGE_BASE -u PLAIN_LANGUAGE_REQUIRE_BASE bash "$mg" --root "$J" --glossary "$GL" 2>&1)"; RC=$?
}
mut_gate 'run-root.sh|out-of-scope:a second row for the same helper'
check    "A4 a repeated relay-table row exits 1" 1 "$RC"
contains "A4 a repeated relay-table row is an ERROR naming it" "$OUT" "check-plain-language: ERROR — relay table row repeated: run-root.sh"
mut_gate 'fx-odd.sh|neither-class'
check    "A4 a malformed relay-table row exits 1" 1 "$RC"
contains "A4 a malformed relay-table row is an ERROR quoting it" "$OUT" \
  "check-plain-language: ERROR — relay table row is not <name>|surface:<file> or <name>|out-of-scope:<reason>: fx-odd.sh|neither-class"
mut_gate 'fx-ok.sh|out-of-scope:a well-formed extra row'
check    "A4 control: a well-formed extra relay-table row exits 0" 0 "$RC"

# an existing surface file that cannot be read (a root user reads it anyway, so the case is skipped)
if [ "$(id -u)" = 0 ]; then
  echo "note - A4 the unreadable-surface case is skipped: running as root, chmod 000 does not stop a read"
else
  chmod 000 "$J/$HOOK"; run_gate "$J"; chmod 644 "$J/$HOOK"
  check    "A4 an unreadable surface file exits 1" 1 "$RC"
  contains "A4 an unreadable surface file is an ERROR naming it" "$OUT" "check-plain-language: ERROR — could not read surface file: $HOOK"
fi
restore_j

# the catch-all: the scan fails with no shape error recorded. A test-side `grep` on PATH fails only
# the per-term count (`grep -n -E …`, exit 2) and hands every other call to the real grep.
REAL_GREP="$(command -v grep)"
mkdir -p "$TMP/failgrep"
printf '#!/usr/bin/env bash\n[ "${1:-}" = "-n" ] && exit 2\nexec "%s" "$@"\n' "$REAL_GREP" > "$TMP/failgrep/grep"
chmod +x "$TMP/failgrep/grep"
run_gate "$J" PATH="$TMP/failgrep:$PATH"
check    "A4 a failing per-term grep exits 1" 1 "$RC"
contains "A4 a failing per-term grep is the catch-all scan ERROR" "$OUT" \
  "check-plain-language: ERROR — could not scan the surface files (a file became unreadable, or a grep failed)"
restore_j
OUT="$(bash "$GATE" --root "$J" --bogus 2>&1)"; RC=$?
check    "A4 an unknown flag exits 1" 1 "$RC"
run_gate "$J"; check "A4 control: the restored fixture exits 0" 0 "$RC"

# ---------------------------------------------------------------------------------------------
# A5 — a newly added glossary term that a surface already uses unexplained
K="$TMP/a5"; mk_tree "$K"; printf 'echo "the lane is running"\n' >> "$K/$HOOK"
write_bl "$K"; commit_all "$K" base
run_gate "$K"; check "A5 control: with the base glossary the lane line passes" 0 "$RC"
RG="$GL2"; run_gate "$K"; RG="$GL"
check    "A5 adding a glossary term the surface uses unexplained exits 1" 1 "$RC"
contains "A5 the file is named" "$OUT" "ABOVE BASELINE: $HOOK"
contains "A5 the new term's use is printed" "$OUT" "$HOOK:3: lane — plain: \"a separate copy of the repo\""

# ---------------------------------------------------------------------------------------------
# A6 — a new hook script is a surface with no list edit
N="$TMP/a6"; mk_tree "$N"; write_bl "$N"; commit_all "$N" base
printf '#!/usr/bin/env bash\necho "the drain is running"\n' > "$N/loomwright/scripts/fx-new.sh"
jq '.hooks.SessionStart[0].hooks += [{"type": "command", "command": "bash \"${PLUGIN_DIR}/scripts/fx-new.sh\""}]' \
  "$N/loomwright/hooks/hooks.json" > "$TMP/h.json" && mv "$TMP/h.json" "$N/loomwright/hooks/hooks.json"
run_gate "$N"
check    "A6 a new hook script with no entry exits 1" 1 "$RC"
contains "A6 the new hook script is a surface" "$OUT" "no baseline entry for surface file loomwright/scripts/fx-new.sh (count 1)"
equals   "A6 the new hook script is counted" 1 "$(count_of "$N" loomwright/scripts/fx-new.sh)"

# ---------------------------------------------------------------------------------------------
# A7 — live repo: the committed baseline holds the live counts
# A `lower the baseline` line is NOT a failure here: the gate's verdict for a count below its
# entry is exit 0, and this leg runs in the gate's own CI step, so asserting its absence would
# fail every later PR that explains a term without regenerating the baseline. It is a note.
OUT="$(env -u PLAIN_LANGUAGE_BASE -u PLAIN_LANGUAGE_REQUIRE_BASE bash "$GATE" 2>&1)"; RC=$?
check "A7 the live repo passes against the committed baseline" 0 "$RC"
[ "$RC" -eq 0 ] || printf '%s\n' "$OUT" | sed 's/^/       /'
case "$OUT" in *"lower the baseline"*)
  echo "note - A7 the live repo prints lower-the-baseline line(s); regenerate with --write-baseline:"
  printf '%s\n' "$OUT" | grep '^lower the baseline' | sed 's/^/       /' ;;
esac

# ---------------------------------------------------------------------------------------------
# A8 — the relay table covers every sibling session-resume.sh names (read from the gate)
SR="$repo_root/loomwright/scripts/session-resume.sh"
TABLE="$(bash "$GATE" --relay-table)"
named="$(grep -vE '^[[:space:]]*#' "$SR" | grep -oE '[A-Za-z0-9_.-]+\.sh' | sort -u)"
nnamed=0
while IFS= read -r nm; do
  [ -n "$nm" ] || continue
  [ -f "$repo_root/loomwright/scripts/$nm" ] || continue
  [ "$nm" = "session-resume.sh" ] && continue
  nnamed=$((nnamed + 1))
  row="$(awk -F'|' -v k="$nm" '$1 == k { print; exit }' <<<"$TABLE")"
  if [ -n "$row" ]; then pass=$((pass+1)); echo "ok   - A8 session-resume.sh names $nm and the relay table classifies it"; else
    fail=$((fail+1)); echo "FAIL - A8 session-resume.sh names $nm on a non-comment line but SESSION_START_CALLS has no row for it (classify it as surface:<file> or out-of-scope:<reason>)"; fi
done <<EOF
$named
EOF
[ "$nnamed" -gt 0 ]; check "A8 session-resume.sh names at least one sibling (the scan is live)" 0 $?
while IFS='|' read -r nm cls; do
  [ -n "$nm" ] || continue
  case "$cls" in
    surface:*) f="${cls#surface:}"
      [ -f "$repo_root/$f" ]; check "A8 the surface file of $nm exists: $f" 0 $? ;;
    out-of-scope:?*) ;;
    *) fail=$((fail+1)); echo "FAIL - A8 relay row for $nm has no surface:/out-of-scope: class" ;;
  esac
done <<EOF
$TABLE
EOF

# ---------------------------------------------------------------------------------------------
# A9 — ci.yml wiring (ci-local.sh derives its gates from these lines)
CI="$repo_root/.github/workflows/ci.yml"
# The step ends at the next step or at the next step-level comment, so a comment written above the
# following step is never read as part of this one.
step="$(awk '/- name: Check plain language/ { on = 1; print; next } on && /^      (- name:|#)/ { exit } on { print }' "$CI")"
contains "A9 ci.yml has the plain-language step" "$step" "- name: Check plain language"
contains "A9 the step fetches main into a dedicated ref" "$step" "git fetch --no-tags --depth=1 origin +refs/heads/main:refs/plain-language/base"
contains "A9 the step points the base at that ref" "$step" "PLAIN_LANGUAGE_BASE: refs/plain-language/base"
contains "A9 the step sets require-base" "$step" 'PLAIN_LANGUAGE_REQUIRE_BASE: "1"'
contains "A9 the step runs the self-test" "$step" "bash scripts/test-check-plain-language.sh"
contains "A9 the step runs the gate" "$step" "bash scripts/check-plain-language.sh"
lacks    "A9 the step carries no || true" "$step" "|| true"
gate_code="$(grep -vE '^[[:space:]]*#' "$GATE")"
lacks    "A9 the gate's code carries no || true" "$gate_code" "|| true"

# ---------------------------------------------------------------------------------------------
# A10 — the gate's is_explained / term ERE mirror score.sh's term_explained (kept in step here)
SCORE="$repo_root/loomwright/evals/plain-language-reports/lib/score.sh"
# sync_line <file> <ERE> -> the first line matching ERE, leading whitespace removed ("" if none)
sync_line() { grep -m 1 -E -e "$2" "$1" | sed 's/^[[:space:]]*//'; }
for spec in \
  'term ERE~^[[:space:]]*pat="\(\^\|' \
  'parenthetical ERE~grep -q -E .*\[\[:alpha:\]\]\+\[\[:space:\]\]\+' \
  'plain-phrase grep~grep -q -i -F -e "\$' \
  'ere_quote~^ere_quote\(\) '; do
  what="${spec%%~*}"; re="${spec#*~}"
  g="$(sync_line "$GATE" "$re")"; s="$(sync_line "$SCORE" "$re")"
  [ -n "$g" ] && [ -n "$s" ]; check "A10 the $what is found in both the gate and score.sh" 0 $?
  # the parameter names differ ($1/$2 in the gate, $line/$plain in score.sh): compare the pattern
  case "$what" in
    'term ERE') # the term variable's name differs: compare around the ere_quote call
      g="${g%%\$(ere_quote*}<term>${g#*\")}"; s="${s%%\$(ere_quote*}<term>${s#*\")}" ;;
    'parenthetical ERE') g="${g#*-E }"; g="${g%% <<<*}"; s="${s#*-E }"; s="${s%% <<<*}" ;;
    'plain-phrase grep') g="${g%%-e *}"; s="${s%%-e *}" ;;
  esac
  equals "A10 the $what is identical in the gate and score.sh" "$s" "$g"
done

echo "---------------------------------------------------------------------------"
echo "test-check-plain-language: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
