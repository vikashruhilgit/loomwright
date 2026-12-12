#!/usr/bin/env bash
# selftest.sh — the plain-language-reports scorer checked WITHOUT a model and without the network.
#
#   bash selftest.sh        one tally `PASS: <n> FAIL: <m>`, exit 1 on any failure
#
# Hermetic: every fixture (a glossary, sample dirs) lives in a `mktemp -d` dir; lib/score.sh is run in
# place with PLAIN_LANGUAGE_GLOSSARY pointing at the fixture glossary. One leg (C) reads the REAL
# glossary over the committed samples, read-only.
#   P   the pins: a clean sample scores exactly 4/4; a jargon-heavy one (no summary, no decision line,
#       unexplained terms, every must-keep literal present) exactly 1/4; a plain one missing one must-keep
#       literal exactly 3/4; an empty / missing report ⇒ NOT_SCORED empty_report; no must-keep list ⇒
#       NOT_SCORED no_keep_list; an unreadable glossary (missing, malformed, no labels) ⇒ every row
#       NOT_SCORED glossary_unreadable; clean + empty ⇒ `average: 4.00/4` and `not_scored: 1`
#   O   outcome_first is lost for a `<path>:<digits>` reference, a `PARK:` line or a `*_RESULT` token in
#       the summary, and for an empty summary; the same items under Details cost nothing
#   D   decision_stated reads its label from the glossary (a fixture label `Decide:` wins over
#       `Your decision:`); `**Your decision:** none` counts; a bare label with no text does not
#   T   terms_explained: plain phrase or a parenthetical on the first-occurrence line explains a term; a
#       later explanation does not; a case_sensitive term (READY) is not matched by `ready`; a term inside
#       a hyphenated word (`lane-launch`) is not a match; the plural (`lanes`) is
#   X   exit 0 with NOT_SCORED rows; exit 2 on a missing samples dir; zero scored ⇒ `average: n/a`
#   M   machine-read text is not prose (under the REAL glossary, whose terms include `park`): the CLEAN
#       sample with its `PARK:` line scores 4/4; a `PARK: ready_for_release` line, a fenced
#       REVIEW_HEAL_RESULT block and an unfenced `*_RESULT` block carrying `decision: READY` cost
#       nothing, nor do a `## REVIEW_HEAL_RESULT` token-only heading block and a `SUPERVISOR_RESULT:`
#       opener block, each also with blank lines between opener and body (the Markdown shape); an
#       unexplained term in prose AFTER such a block (after its body's blank line) is still caught, and so is one
#       after a line that only NAMES a block (a bullet, a backticked sentence, a heading with more
#       words) or opens with a backticked `PARK:` — those lines are prose; a fenced body after a
#       `## REVIEW_HEAL_RESULT` opener and a blank line is the block's body, so the first blank line after
#       the fence ends the block and an unexplained term in the next prose line is still caught
#   H   `score.sh --help` prints the whole header comment, through its EXIT: and HONEST LIMITS: lines
#   C   the committed samples/before set under the real glossary: every row scored, none NOT_SCORED
# bash 3.2 + BSD userland + jq.
set -uo pipefail

LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITE="$(cd "$LIB/.." && pwd)"
SCORE="$LIB/score.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }
WORK="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

echo "== plain-language-reports eval selftest ($SUITE)"
command -v jq >/dev/null 2>&1 || no "required tool missing: jq"

G="$WORK/glossary.json"
cat > "$G" <<'EOF'
{
  "schema_version": 1,
  "labels": {"done": "Done:", "not_done": "Not done:", "decision": "Your decision:", "details": "Details"},
  "terms": [
    {"term": "drain", "plain": "the review-and-fix loop"},
    {"term": "lane", "plain": "a separate copy of the repo"},
    {"term": "Phase 4.5", "plain": "the final review of the whole change"},
    {"term": "READY", "plain": "ready to merge", "case_sensitive": true}
  ]
}
EOF

# mk <samples dir> <name> <report text or -none-> [<keep literal>...] — one sample dir; no keep literal ⇒
# no keep.txt at all
mk() {
  local d="$1/$2" body="$3"; shift 3
  mkdir -p "$d"
  [ "$body" = "-none-" ] || printf '%s' "$body" > "$d/report.md"
  if [ "$#" -gt 0 ]; then printf '%s\n' "$@" > "$d/keep.txt"; fi
}
# score <samples dir> [<glossary>] — run the scorer, stdout+exit into $OUT / $RC
score() {
  local g="${2:-$G}"
  OUT="$(PLAIN_LANGUAGE_GLOSSARY="$g" bash "$SCORE" "$1" 2>"$WORK/err")"; RC=$?
}
# row <name> — the scorer's row for that sample
row() { awk -v n="$1" '$1 == n { sub(/^[^ ]+ /, ""); print; exit }' <<<"$OUT"; }
# expect <label> <name> <want-prefix>
expect() {
  local got; got="$(row "$2")"
  case "$got" in "$3"*) ok "$1 ($got)" ;; *) no "$1: want '$3…', got '$got'" ;; esac
}

CLEAN='Done: the change is reviewed and its pull request is open.
Not done: nothing.
Your decision: merge the pull request when you are happy with it.

## Details
- PR: https://example.invalid/pr/7 (head abc1234)
- Checks: `ci` and `lint-docs` pass.
- The drain (the review-and-fix loop) ran one round; Phase 4.5 (the final review of the whole change) passed.
- One lane (a separate copy of the repo) did the work; status READY (ready to merge).
- Result block: REVIEW_HEAL_RESULT at loomwright/docs/x.md:12
PARK: none
'
JARGON='PR #7 is READY after one drain round and Phase 4.5 passed in the lane.
- PR: https://example.invalid/pr/7 (head abc1234)
- Checks: `ci`, `lint-docs`.
'

# ---- P: the pins -----------------------------------------------------------------------------------
P="$WORK/p"; mkdir -p "$P"
mk "$P" clean "$CLEAN" 'https://example.invalid/pr/7' 'lint-docs'
mk "$P" jargon "$JARGON" 'https://example.invalid/pr/7' 'lint-docs'
mk "$P" dropped "$CLEAN" 'https://example.invalid/pr/7' 'lint-docs' 'suite (2)'
mk "$P" empty '' 'https://example.invalid/pr/7'
mk "$P" blank '

' 'https://example.invalid/pr/7'
mk "$P" missing -none- 'https://example.invalid/pr/7'
mk "$P" nokeep "$CLEAN"
mkdir -p "$P/blankkeep"; printf '%s' "$CLEAN" > "$P/blankkeep/report.md"; printf '\n  \n' > "$P/blankkeep/keep.txt"
score "$P"
expect "P clean sample scores exactly 4/4" clean "4/4 outcome_first:1 decision_stated:1 terms_explained:1 details_kept:1"
expect "P jargon-heavy sample scores exactly 1/4" jargon "1/4 outcome_first:0 decision_stated:0 terms_explained:0 details_kept:1"
expect "P plain sample missing one must-keep literal scores exactly 3/4" dropped "3/4 outcome_first:1 decision_stated:1 terms_explained:1 details_kept:0"
expect "P empty report ⇒ NOT_SCORED empty_report" empty "NOT_SCORED empty_report"
expect "P whitespace-only report ⇒ NOT_SCORED empty_report" blank "NOT_SCORED empty_report"
expect "P missing report.md ⇒ NOT_SCORED empty_report" missing "NOT_SCORED empty_report"
expect "P no keep.txt ⇒ NOT_SCORED no_keep_list" nokeep "NOT_SCORED no_keep_list"
expect "P blank keep.txt ⇒ NOT_SCORED no_keep_list" blankkeep "NOT_SCORED no_keep_list"
if grep -qx 'not_scored: 5' <<<"$OUT"; then ok "P not_scored counts all five NOT_SCORED rows"
else no "P not_scored: want 5, got '$(printf '%s\n' "$OUT" | grep '^not_scored:')'"; fi
# (4 + 1 + 3) / 3 scored = 2.67 — the five NOT_SCORED rows are out of the average
if grep -qx 'average: 2.67/4' <<<"$OUT"; then ok "P average over the three scored rows only (2.67/4)"
else no "P average: want 2.67/4, got '$(printf '%s\n' "$OUT" | grep '^average:')'"; fi

CE="$WORK/ce"; mkdir -p "$CE"
mk "$CE" a-clean "$CLEAN" 'https://example.invalid/pr/7'
mk "$CE" b-empty '' 'https://example.invalid/pr/7'
score "$CE"
if [ "$(printf '%s\n' "$OUT" | grep -E '^(average|not_scored):')" = "average: 4.00/4
not_scored: 1" ]; then ok "P clean + empty sample ⇒ average: 4.00/4, not_scored: 1"
else no "P clean + empty: got '$(printf '%s\n' "$OUT" | tr '\n' '|')'"; fi

for gcase in missing malformed nolabels; do
  case "$gcase" in
    missing) gf="$WORK/no-such-glossary.json" ;;
    malformed) gf="$WORK/bad.json"; printf '{"labels": ' > "$gf" ;;
    nolabels) gf="$WORK/nolabels.json"; printf '{"terms": []}\n' > "$gf" ;;
  esac
  score "$CE" "$gf"
  if [ "$(row a-clean)" = "NOT_SCORED glossary_unreadable" ] && [ "$(row b-empty)" = "NOT_SCORED glossary_unreadable" ] \
     && grep -qx 'not_scored: 2' <<<"$OUT" && grep -qx 'average: n/a' <<<"$OUT" && [ "$RC" = 0 ]; then
    ok "P $gcase glossary ⇒ every row NOT_SCORED glossary_unreadable, not_scored: 2, average: n/a, exit 0"
  else no "P $gcase glossary: rc=$RC '$(printf '%s\n' "$OUT" | tr '\n' '|')'"; fi
done

# ---- O: outcome_first ------------------------------------------------------------------------------
O="$WORK/o"; mkdir -p "$O"
base_tail='Not done: nothing.
Your decision: none

## Details
- PR: https://example.invalid/pr/7
'
mk "$O" pathline "Done: fixed the parser at loomwright/scripts/x.sh:42.
$base_tail" 'pr/7'
mk "$O" parkline "Done: stopped.
PARK: validation_unrun
$base_tail" 'pr/7'
mk "$O" result "Done: wrote the SUPERVISOR_RESULT block.
$base_tail" 'pr/7'
mk "$O" nosummary "

## Details
- PR: https://example.invalid/pr/7
" 'pr/7'
mk "$O" belowdetails "Done: the parser is fixed.
$base_tail- loomwright/scripts/x.sh:42
PARK: validation_unrun
SUPERVISOR_RESULT
" 'pr/7'
mk "$O" timeofday "Done: finished at 10:30 on 2026-12-12.
$base_tail" 'pr/7'
score "$O"
expect "O a path:line in the summary loses outcome_first" pathline "3/4 outcome_first:0"
expect "O a PARK: line in the summary loses outcome_first" parkline "3/4 outcome_first:0"
expect "O a *_RESULT token in the summary loses outcome_first" result "3/4 outcome_first:0"
expect "O a blank summary loses outcome_first (and has no decision line)" nosummary "2/4 outcome_first:0 decision_stated:0"
expect "O the same items under Details cost nothing" belowdetails "4/4"
expect "O a time of day is not a path:line" timeofday "4/4"

# ---- D: decision_stated ----------------------------------------------------------------------------
D="$WORK/d"; mkdir -p "$D"
mk "$D" bold "Done: x.
**Your decision:** none

## Details
y
" 'y'
mk "$D" bare "Done: x.
Your decision:

## Details
y
" 'y'
mk "$D" below "Done: x.

## Details
Your decision: merge it
" 'merge it'
mk "$D" decide "Done: x.
Decide: merge it

## Details
y
" 'y'
score "$D"
expect "D **Your decision:** none counts" bold "4/4"
expect "D a bare label with no text does not count" bare "3/4 outcome_first:1 decision_stated:0"
expect "D a decision line under Details does not count" below "3/4 outcome_first:1 decision_stated:0"
expect "D the default label is not Decide:" decide "3/4 outcome_first:1 decision_stated:0"
jq '.labels.decision = "Decide:"' "$G" > "$WORK/decide.json"
score "$D" "$WORK/decide.json"
expect "D the label comes from the glossary (Decide: now counts)" decide "4/4"
expect "D the label comes from the glossary (Your decision: no longer counts)" bold "3/4 outcome_first:1 decision_stated:0"

# ---- T: terms_explained ----------------------------------------------------------------------------
T="$WORK/t"; mkdir -p "$T"
tpl() { printf 'Done: x.\nYour decision: none\n\n## Details\n%s\n' "$1"; }
mk "$T" plain "$(tpl 'The review-and-fix loop ran; the drain is over.')" 'x'
mk "$T" paren "$(tpl 'The drain (the loop that fixes review findings) ran.')" 'x'
mk "$T" later "$(tpl 'The drain ran.
The drain is the review-and-fix loop.')" 'x'
mk "$T" lower "$(tpl 'It is ready to go.')" 'x'
mk "$T" upper "$(tpl 'It is READY.')" 'x'
mk "$T" hyphen "$(tpl 'Run lane-launch next.')" 'x'
mk "$T" plural "$(tpl 'Two lanes ran.')" 'x'
mk "$T" dotted "$(tpl 'Phase 4.5 passed.')" 'x'
mk "$T" onefword "$(tpl 'The drain (x) ran.')" 'x'
score "$T"
expect "T the plain phrase on the first-occurrence line explains the term" plain "4/4"
expect "T a parenthetical on the first-occurrence line explains the term" paren "4/4"
expect "T an explanation only on a later line does not" later "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "T a case_sensitive term (READY) is not matched by lowercase ready" lower "4/4"
expect "T an uppercase READY with no explanation is unexplained" upper "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "T a term inside a hyphenated word is not a match" hyphen "4/4"
expect "T the plural is a match" plural "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "T a term with a dot (Phase 4.5) matches literally" dotted "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "T a one-word parenthetical is not an explanation" onefword "3/4 outcome_first:1 decision_stated:1 terms_explained:0"

# ---- X: exit codes and the empty set ---------------------------------------------------------------
score "$P"; [ "$RC" = 0 ] && ok "X exit 0 with NOT_SCORED rows" || no "X exit with NOT_SCORED rows: $RC"
score "$WORK/no-such-dir"; [ "$RC" = 2 ] && ok "X a missing samples dir is a usage error (exit 2)" || no "X missing dir: rc=$RC"
mkdir -p "$WORK/none"; score "$WORK/none"
if [ "$RC" = 0 ] && [ "$OUT" = "average: n/a
not_scored: 0" ]; then ok "X an empty samples dir ⇒ average: n/a, not_scored: 0"
else no "X empty samples dir: rc=$RC '$(printf '%s\n' "$OUT" | tr '\n' '|')'"; fi

# ---- M: machine-read text is not prose, under the real glossary ------------------------------------
REAL_G="$(cd "$SUITE/../.." && pwd)/skills/plain-language/glossary.json"
M="$WORK/m"; mkdir -p "$M"
mhead='Done: the change is reviewed and its pull request is open.
Not done: nothing.
Your decision: none

## Details
'
mk "$M" clean "$CLEAN" 'https://example.invalid/pr/7'
mk "$M" parkline "${mhead}PARK: ready_for_release
" 'ready_for_release'
mk "$M" fenced "${mhead}\`\`\`
REVIEW_HEAL_RESULT
- schema_version: 2
- decision: READY
\`\`\`
" 'REVIEW_HEAL_RESULT'
mk "$M" resultblock "${mhead}REVIEW_HEAL_RESULT
- decision: READY
- termination_reason: converged

The checks passed.
" 'REVIEW_HEAL_RESULT'
mk "$M" afterblock "${mhead}\`\`\`
decision: READY
\`\`\`
The lane stopped at READY.
" 'decision: READY'
mk "$M" headblock "${mhead}## REVIEW_HEAL_RESULT
- decision: READY
- termination_reason: converged

The checks passed.
" 'REVIEW_HEAL_RESULT'
mk "$M" colonblock "${mhead}SUPERVISOR_RESULT:
- status: READY

The checks passed.
" 'SUPERVISOR_RESULT'
# the Markdown shape: opener, blank line(s), body — the blanks after the opener do not end the block
mk "$M" headblank "${mhead}## REVIEW_HEAL_RESULT


- decision: READY
- termination_reason: converged

The checks passed.
" 'REVIEW_HEAL_RESULT'
mk "$M" colonblank "${mhead}SUPERVISOR_RESULT:

- status: READY
" 'SUPERVISOR_RESULT'
mk "$M" headblankafter "${mhead}## REVIEW_HEAL_RESULT

- decision: READY

The lane stopped.
" 'REVIEW_HEAL_RESULT'
mk "$M" headfenceafter "Done: x
Your decision: none

## REVIEW_HEAL_RESULT

\`\`\`
decision: READY
\`\`\`

The lane stopped.

## Details
- see above
" 'see above'
# a line that only NAMES a result block, or quotes a PARK: code, is prose — what follows it is still read
mk "$M" namebullet "${mhead}- REVIEW_HEAL_RESULT: decision READY (ready to merge)
- the lane L8 drain stopped
" 'REVIEW_HEAL_RESULT'
mk "$M" namesentence "${mhead}\`SUPERVISOR_RESULT\` came back and the drain kept going.
The worktree was removed.
" 'SUPERVISOR_RESULT'
mk "$M" nameheading "${mhead}## SUPERVISOR_RESULT summary
The lane stopped.
" 'SUPERVISOR_RESULT'
mk "$M" parkprose "${mhead}\`PARK:\` lines mean the lane stopped.
" 'PARK:'
score "$M" "$REAL_G"
expect "M the CLEAN sample with its PARK: line scores 4/4 under the real glossary" clean "4/4 outcome_first:1 decision_stated:1 terms_explained:1 details_kept:1"
expect "M a PARK: line under Details is not an unexplained term" parkline "4/4"
expect "M a fenced REVIEW_HEAL_RESULT block with decision: READY is not an unexplained term" fenced "4/4"
expect "M an unfenced *_RESULT block through the next blank line is not an unexplained term" resultblock "4/4"
expect "M an unexplained term in prose after a machine-read block is still caught" afterblock "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "M a heading that is only the ## REVIEW_HEAL_RESULT token opens a block" headblock "4/4"
expect "M a bare SUPERVISOR_RESULT: opener line opens a block" colonblock "4/4"
expect "M a ## REVIEW_HEAL_RESULT heading, blank lines, then its body is one block" headblank "4/4"
expect "M a SUPERVISOR_RESULT: opener, a blank line, then its body is one block" colonblank "4/4"
expect "M prose after the body's terminating blank line is still read" headblankafter "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "M opener, blank, fenced body, blank, then prose: the prose is still read" headfenceafter "2/4 outcome_first:0 decision_stated:1 terms_explained:0"
expect "M a prose bullet naming a *_RESULT block is prose, the next line still read" namebullet "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "M a backticked *_RESULT name in a sentence is prose, the next line still read" namesentence "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "M a heading with words after the *_RESULT token is prose, the next line still read" nameheading "3/4 outcome_first:1 decision_stated:1 terms_explained:0"
expect "M a sentence opening with a backticked PARK: is prose, not a PARK: line" parkprose "3/4 outcome_first:1 decision_stated:1 terms_explained:0"

# ---- H: --help prints the whole header comment ----------------------------------------------------
HELP="$(bash "$SCORE" --help)"; RC=$?
if [ "$RC" = 0 ] && grep -q '^EXIT:' <<<"$HELP" && grep -q '^HONEST LIMITS:' <<<"$HELP"; then
  ok "H --help prints the header through EXIT: and HONEST LIMITS:"
else no "H --help: rc=$RC, EXIT:/HONEST LIMITS: missing"; fi

# ---- C: the committed samples under the real glossary ----------------------------------------------
committed=0
for d in "$SUITE"/samples/*/; do
  [ -d "$d" ] || continue
  committed=$((committed + 1))
  score "${d%/}" "$REAL_G"
  rows="$(printf '%s\n' "$OUT" | grep -cvE '^(average|not_scored):')"
  if [ "$RC" = 0 ] && [ "$rows" -gt 0 ] && grep -qx 'not_scored: 0' <<<"$OUT" \
     && ! grep -q 'NOT_SCORED' <<<"$OUT"; then
    ok "C ${d%/} — every committed sample scored ($rows rows) under the real glossary"
  else no "C ${d%/}: rc=$RC '$(printf '%s\n' "$OUT" | tr '\n' '|')'"; fi
done
[ "$committed" -gt 0 ] || no "C no committed sample set under $SUITE/samples"

echo "PASS: $pass FAIL: $fail"
[ "$fail" -eq 0 ]
