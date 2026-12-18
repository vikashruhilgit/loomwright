#!/usr/bin/env bash
# park-plain.sh — one plain sentence for a park: why an /automate item stopped and what the owner can do.
#
# USAGE
#   park-plain.sh <text>      the text that carries the park: a `PARK: <code>` line, or a message with one in it
#   park-plain.sh < file      no argument: the text is read from stdin
#
# OUTPUT (stdout, always at least two lines)
#   line 1   the sentence for the FIRST `PARK: <code>` anywhere in the text, from
#            skills/plain-language/park-reasons.json `.reasons[<code>]`; for a code with no sentence, or a text
#            with no code, the list's `.generic`; when the list is missing, unreadable or not JSON (or jq is
#            absent), the generic sentence written into this script.
#   then     the input text, verbatim (its detail after the code included), so nothing the owner or a reader
#            needs is lost: the sentence is added before the text, never instead of it.
#
# EXIT  always 0 — a fail-SAFE reader: a caller (automate-next-step.sh's park instruction and its GATE-park
#       notification) that gets nothing usable just leaves the sentence out; the park itself never depends on it.
#
# ENV   PARK_PLAIN_REASONS   the list's path (default: ../skills/plain-language/park-reasons.json beside this
#                            script's real location, symlinks followed — a test's scripts/ copy of symlinks
#                            still finds the plugin's list)
#       JQ                   the jq binary (default: jq)
#
# The codes are owned by the scripts that print them; test-park-plain.sh harvests them and fails on a code
# the list has no sentence for. bash 3.2-safe.
set -u
export LC_ALL=C

GENERIC="stopped for a reason Loomwright doesn't have a plain explanation for yet"

src="${BASH_SOURCE[0]}"
while [ -L "$src" ]; do
  t="$(readlink "$src")" || break
  case "$t" in /*) src="$t" ;; *) src="$(dirname "$src")/$t" ;; esac
done
HERE="$(cd "$(dirname "$src")" 2>/dev/null && pwd)"
LIST="${PARK_PLAIN_REASONS:-$HERE/../skills/plain-language/park-reasons.json}"
JQ="${JQ:-jq}"

if [ "$#" -gt 0 ]; then text="$1"; else text="$(cat 2>/dev/null)"; fi

code=""
re='PARK: ([a-z_][a-z0-9_]*)'
if [[ $text =~ $re ]]; then code="${BASH_REMATCH[1]}"; fi

s=""
if [ -n "$code" ]; then
  s="$("$JQ" -r --arg c "$code" '.reasons[$c] // empty | select(type == "string")' "$LIST" 2>/dev/null | head -n 1)"
fi
if [ -z "$s" ]; then
  s="$("$JQ" -r '.generic // empty | select(type == "string")' "$LIST" 2>/dev/null | head -n 1)"
fi
[ -n "$s" ] || s="$GENERIC"

printf '%s\n' "$s"
printf '%s\n' "$text"
exit 0
