#!/usr/bin/env bash
# score.sh — score captured owner-facing final reports for plain language. Deterministic, model-free.
#
#   bash score.sh [<samples dir>]     default: the committed before-set, <suite>/samples/before
#
# A sample is one sub-directory of <samples dir> holding
#   report.md   the captured final report, as the owner saw it
#   keep.txt    its must-keep list: one literal per non-blank line (a PR link, a check name, a sha)
#
# Four criteria, one point each, every criterion starting at 0 and set to 1 only when it holds:
#   outcome_first    a non-empty summary sits above the first `Details` heading (an ATX heading whose
#                    text is glossary.json .labels.details) and carries no `<path>:<digits>` reference,
#                    no `PARK:` line and no `*_RESULT` token
#   decision_stated  that summary has a line starting with glossary.json .labels.decision (bullet marks
#                    and `**` ignored) followed by some text (`none` counts)
#   terms_explained  every glossary.json .terms entry present in the report's prose is, at its FIRST
#                    occurrence, on a line that also carries its plain phrase or a parenthetical of two or
#                    more words. Machine-read text is not prose and is skipped: a line opening with
#                    `PARK:` (no bullet, no backtick), a fenced block (``` or ~~~), and a `*_RESULT`
#                    block (a line that is only a `<NAME>_RESULT` token, optionally with a trailing `:` or
#                    as an ATX heading `## <NAME>_RESULT`, through the first blank line after its body —
#                    blank lines straight after the opener are skipped, and a fenced block there is the
#                    body; a bullet, sentence
#                    or heading with other words on it is prose) — skills/plain-language/SKILL.md keeps those
#                    byte-identical, so a term inside them is never the owner-facing first occurrence
#   details_kept     every keep.txt literal is in the report (fixed-string match)
# A report with no `Details` heading has no summary, so it scores 0 on the first two.
#
# OUTPUT (stdout), one row per sample in name order, then two summary lines:
#   <sample> <N>/4 outcome_first:<0|1> decision_stated:<0|1> terms_explained:<0|1> details_kept:<0|1>
#   <sample> NOT_SCORED <reason>      reason: glossary_unreadable | empty_report | no_keep_list
#   average: <x.xx>/4                 over SCORED rows only (`average: n/a` when none was scored)
#   not_scored: <n>
# A sample the grader cannot score is never reported as passing and never enters the average.
#
# The glossary is <plugin>/skills/plain-language/glossary.json, or $PLAIN_LANGUAGE_GLOSSARY when set
# (the selftest's seam). It is the only home of the labels and the terms; nothing here restates them.
#
# EXIT: always 0 — the eval is advisory, never a merge gate; 2 on a usage error only.
# HONEST LIMITS: term matching is whole-word (`-` and `_` count as word characters) with an optional
# plural `s`, so inflected forms (`parked`, `healing`) are not seen; a parenthetical anywhere on the
# first-occurrence line counts as the explanation; the path:line check is a pattern, not a parser; a
# machine-read block is recognised only by the three shapes above, so an unfenced, unlabelled one (a bare
# `AUTONOMOUS_RUN` summary) is read as prose.
# bash 3.2 + BSD userland + jq.
set -u

LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITE="$(cd "$LIB/.." && pwd)"
PLUGIN="$(cd "$SUITE/../.." && pwd)"
GLOSSARY="${PLAIN_LANGUAGE_GLOSSARY:-$PLUGIN/skills/plain-language/glossary.json}"

case "${1:-}" in
  -h|--help) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "${BASH_SOURCE[0]}"; exit 0 ;;
esac
[ "$#" -le 1 ] || { echo "score.sh: usage: score.sh [<samples dir>]" >&2; exit 2; }
SAMPLES="${1:-$SUITE/samples/before}"
[ -d "$SAMPLES" ] || { echo "score.sh: samples dir not found: $SAMPLES" >&2; exit 2; }

# --- the glossary: labels + terms, read once ------------------------------------------------------
gloss_ok=0; decision_label=""; details_label=""; terms_tsv=""
if command -v jq >/dev/null 2>&1 \
   && jq -e '(.labels.decision | type == "string" and length > 0)
             and (.labels.details | type == "string" and length > 0)
             and (.terms | type == "array")
             and all(.terms[]; (.term | type == "string" and length > 0) and (.plain | type == "string" and length > 0))' \
        "$GLOSSARY" >/dev/null 2>&1; then
  decision_label="$(jq -r '.labels.decision' "$GLOSSARY")"
  details_label="$(jq -r '.labels.details' "$GLOSSARY")"
  terms_tsv="$(jq -r '.terms[] | [.term, .plain, (if .case_sensitive == true then "1" else "0" end)] | @tsv' "$GLOSSARY")"
  gloss_ok=1
fi

# has_text <file> — the file exists and holds a non-blank line
has_text() { [ -f "$1" ] && grep -q '[^[:space:]]' "$1"; }

# summary_of <report> — the lines above the first Details heading; prints nothing (exit 1) without one
summary_of() {
  DL="$details_label" awk '
    { line = $0; sub(/\r$/, "", line) }
    line ~ /^#+[ \t]+/ {
      h = line; sub(/^#+[ \t]+/, "", h); sub(/[ \t#]+$/, "", h)
      if (h == ENVIRON["DL"]) { found = 1; exit }
    }
    { buf = buf line "\n" }
    END { if (found) { printf "%s", buf; exit 0 } exit 1 }' "$1"
}

# ere_quote <text> — the text as an ERE that matches it literally
ere_quote() { printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g'; }

# prose_of <report> — the report with its machine-read lines blanked (a `PARK:` line, a fenced block, a
# `*_RESULT` block through the first blank line after its body); line count kept. Both openers are matched on the RAW line,
# never a markup-stripped copy, so a prose bullet or sentence that merely names one is still prose.
# A `*_RESULT` block is `result` 1 from its opener until its first non-blank body line, then 2: blank
# lines straight after the opener (the Markdown heading, blank line, body shape) are skipped, and only a
# blank line AFTER a body line ends the block. A fenced block inside an open `*_RESULT` block is its body
# (result 2), so the first blank line after the closing fence ends the block
prose_of() {
  awk '
    { line = $0; sub(/\r$/, "", line) }
    fence { if (line ~ /^[ \t]*(```|~~~)/) fence = 0; print ""; next }
    line ~ /^[ \t]*(```|~~~)/ { fence = 1; if (result) result = 2; print ""; next }
    result && line !~ /[^ \t]/ { if (result == 2) result = 0; print ""; next }
    result { result = 2; print ""; next }
    line ~ /^[ \t]*PARK:/ { print ""; next }
    line ~ /^[ \t]*(#+[ \t]+)?[A-Z][A-Z0-9_]*_RESULT:?[ \t]*$/ { result = 1; print ""; next }
    { print line }' "$1"
}

# term_explained <prose> <term> <plain> <case_sensitive> — 0 when the term is absent from the prose text,
# or its first line also carries the plain phrase or a parenthetical of two or more words
term_explained() {
  local prose="$1" term="$2" plain="$3" cs="$4" pat line ci=""
  [ "$cs" = 1 ] || ci="-i"
  pat="(^|[^[:alnum:]_-])$(ere_quote "$term")s?([^[:alnum:]_-]|\$)"
  line="$(grep -m 1 -E $ci -e "$pat" <<<"$prose")"
  [ -n "$line" ] || return 0
  grep -q -i -F -e "$plain" <<<"$line" && return 0
  grep -q -E '\([^()]*[[:alpha:]]+[[:space:]]+[[:alpha:]]+[^()]*\)' <<<"$line" && return 0
  return 1
}

scored_count=0; not_scored=0; total=0
for dir in "$SAMPLES"/*/; do
  [ -d "$dir" ] || continue
  dir="${dir%/}"; name="${dir##*/}"; rep="$dir/report.md"; keep="$dir/keep.txt"

  row=""
  [ "$gloss_ok" = 1 ] || row="NOT_SCORED glossary_unreadable"
  [ -n "$row" ] || has_text "$rep" || row="NOT_SCORED empty_report"
  [ -n "$row" ] || has_text "$keep" || row="NOT_SCORED no_keep_list"
  if [ -n "$row" ]; then printf '%s %s\n' "$name" "$row"; not_scored=$((not_scored+1)); continue; fi

  outcome_first=0
  decision_stated=0
  terms_explained=0
  details_kept=0

  summary=""; has_summary=0
  if summary="$(summary_of "$rep")"; then has_summary=1; fi

  # outcome_first
  sum_ok=0
  if [ "$has_summary" = 1 ] && grep -q '[^[:space:]]' <<<"$summary"; then
    sum_ok=1
    grep -q -E '[A-Za-z0-9_.~/-]*[./][A-Za-z0-9_.~/-]*:[0-9]+' <<<"$summary" && sum_ok=0
    grep -q -E '(^|[^A-Za-z_])PARK:' <<<"$summary" && sum_ok=0
    grep -q -E '[A-Z][A-Z_]*_RESULT' <<<"$summary" && sum_ok=0
  fi
  [ "$sum_ok" = 1 ] && outcome_first=1

  # decision_stated — the label at the start of a summary line, with text after it
  dec_ok=0
  if [ "$has_summary" = 1 ]; then
    dec_ok="$(printf '%s\n' "$summary" | LBL="$decision_label" awk '
      { l = $0; gsub(/\*\*/, "", l); sub(/^[ \t]*([-*+][ \t]+)?/, "", l)
        if (index(l, ENVIRON["LBL"]) == 1) {
          rest = substr(l, length(ENVIRON["LBL"]) + 1)
          if (rest ~ /[^ \t]/) { ok = 1 }
        } }
      END { print (ok ? 1 : 0) }')"
  fi
  [ "$dec_ok" = 1 ] && decision_stated=1

  # terms_explained — every term present in the prose explained at its first occurrence
  prose="$(prose_of "$rep")"
  terms_ok=1
  while IFS="$(printf '\t')" read -r t_term t_plain t_cs; do
    [ -n "$t_term" ] || continue
    term_explained "$prose" "$t_term" "$t_plain" "$t_cs" || { terms_ok=0; break; }
  done <<EOF
$terms_tsv
EOF
  [ "$terms_ok" = 1 ] && terms_explained=1

  # details_kept — every must-keep literal present
  keep_ok=1
  while IFS= read -r lit || [ -n "$lit" ]; do
    lit="${lit%$(printf '\r')}"
    grep -q '[^[:space:]]' <<<"$lit" || continue
    grep -q -F -e "$lit" "$rep" || { keep_ok=0; break; }
  done < "$keep"
  [ "$keep_ok" = 1 ] && details_kept=1

  n=$((outcome_first + decision_stated + terms_explained + details_kept))
  total=$((total + n))
  scored_count=$((scored_count+1))
  printf '%s %s/4 outcome_first:%s decision_stated:%s terms_explained:%s details_kept:%s\n' \
    "$name" "$n" "$outcome_first" "$decision_stated" "$terms_explained" "$details_kept"
done

if [ "$scored_count" -gt 0 ]; then
  awk -v t="$total" -v c="$scored_count" 'BEGIN { printf "average: %.2f/4\n", t / c }'
else
  echo "average: n/a"
fi
echo "not_scored: $not_scored"
exit 0
