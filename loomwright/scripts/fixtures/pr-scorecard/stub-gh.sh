#!/usr/bin/env bash
# stub-gh.sh — the `gh` test double for test-pr-scorecard.sh (reached through LOOMWRIGHT_GH_BIN).
# No network. Every call is appended to "$PRSC_STUB_DIR/calls.log" (one line, argv joined by spaces).
#
# State, all under $PRSC_STUB_DIR:
#   prview.json     what `gh pr view <url> --json …` prints (headRefOid, headRefName, baseRefName)
#   login           the current identity `gh api user --jq .login` prints
#   comments.json   the PR's issue comments (a JSON array); `--paginate` prints it as TWO pages
#                   (two arrays) when it holds more than one comment, as gh does for a long list
#   fail.<op>       when present, that call fails (exit 1, a gh-like stderr line):
#                   view | user | list | create | edit
#   comments.raw    when present, the comment-list call prints this file as is and exits 0 (a gh
#                   that succeeds with a list that does not parse)
#
# Refused calls (the scorecard never merges, never edits the PR, never deletes): any `pr merge`,
# any `pr edit`, any `api` call whose path holds `/pulls`, and any DELETE method. Each is appended
# to "$PRSC_STUB_DIR/forbidden.log" and exits 97, so a suite that asserts forbidden.log is empty
# fails on it. Any call this stub does not model goes to "$PRSC_STUB_DIR/unknown.log", exit 1.
set -u
S="${PRSC_STUB_DIR:-}"
[ -n "$S" ] && [ -d "$S" ] || { echo "stub-gh: PRSC_STUB_DIR is not set to a directory" >&2; exit 98; }
printf '%s\n' "$*" >> "$S/calls.log"

forbid() { printf '%s\n' "$*" >> "$S/forbidden.log"; echo "stub-gh: refused call: $*" >&2; exit 97; }
fail_if() { if [ -e "$S/fail.$1" ]; then echo "stub-gh: HTTP 401: Bad credentials (simulated $1 failure)" >&2; exit 1; fi; }

prev=""
for a in "$@"; do
  case "$a" in */pulls|*/pulls/*) forbid "$@" ;; DELETE|-XDELETE|--method=DELETE) forbid "$@" ;; esac
  case "$prev $a" in "pr merge"|"pr edit") forbid "$@" ;; esac
  prev="$a"
done

method=GET; path=""; input=""; paginate=0
if [ "${1:-}" = pr ] && [ "${2:-}" = view ]; then
  fail_if view
  cat "$S/prview.json"
  exit 0
fi
[ "${1:-}" = api ] || { printf '%s\n' "$*" >> "$S/unknown.log"; echo "stub-gh: unmodelled call: $*" >&2; exit 1; }
shift
while [ $# -gt 0 ]; do
  case "$1" in
    -X|--method) method="${2:-}"; shift 2 ;;
    --input) input="${2:-}"; shift 2 ;;
    --jq) shift 2 ;;
    --paginate) paginate=1; shift ;;
    -*) shift ;;
    *) path="$1"; shift ;;
  esac
done

case "$method $path" in
  "GET user")
    fail_if user
    cat "$S/login"
    ;;
  "GET repos/"*/issues/*/comments)
    fail_if list
    if [ -f "$S/comments.raw" ]; then cat "$S/comments.raw"; exit 0; fi
    [ -f "$S/comments.json" ] || echo '[]' > "$S/comments.json"
    if [ "$paginate" -eq 1 ] && [ "$(jq 'length' "$S/comments.json")" -gt 1 ]; then
      jq -c '.[0:1]' "$S/comments.json"; jq -c '.[1:]' "$S/comments.json"
    else
      jq -c '.' "$S/comments.json"
    fi
    ;;
  "PATCH repos/"*/issues/comments/*)
    fail_if edit
    id="${path##*/}"
    jq -e '.body | strings' "$input" >/dev/null 2>&1 || { echo "stub-gh: HTTP 422: no body in --input" >&2; exit 1; }
    jq -e --argjson id "$id" 'any(.[]; .id == $id)' "$S/comments.json" >/dev/null 2>&1 \
      || { echo "stub-gh: HTTP 404: Not Found (comment $id)" >&2; exit 1; }
    jq --argjson id "$id" --slurpfile in "$input" 'map(if .id == $id then .body = $in[0].body else . end)' \
      "$S/comments.json" > "$S/comments.tmp" && mv "$S/comments.tmp" "$S/comments.json"
    jq -c --argjson id "$id" '.[] | select(.id == $id)' "$S/comments.json"
    ;;
  "POST repos/"*/issues/*/comments)
    fail_if create
    [ -f "$S/comments.json" ] || echo '[]' > "$S/comments.json"
    jq -e '.body | strings' "$input" >/dev/null 2>&1 || { echo "stub-gh: HTTP 422: no body in --input" >&2; exit 1; }
    jq --slurpfile in "$input" --arg login "$(cat "$S/login")" '
      ((map(.id) | max // 999) + 1) as $id
      | . + [{id: $id, user: {login: $login}, body: $in[0].body,
              created_at: ("2026-12-17T00:00:" + ((length + 10) | tostring) + "Z")}]' \
      "$S/comments.json" > "$S/comments.tmp" && mv "$S/comments.tmp" "$S/comments.json"
    jq -c 'last' "$S/comments.json"
    ;;
  *)
    printf '%s\n' "api $method $path" >> "$S/unknown.log"; echo "stub-gh: unmodelled api call: $method $path" >&2; exit 1 ;;
esac
exit 0
