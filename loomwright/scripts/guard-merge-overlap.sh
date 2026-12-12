#!/usr/bin/env bash
# guard-merge-overlap.sh — PreToolUse[Bash] guard: a PR merge into a base branch that a live parallel /automate wave
# builds on is checked against that wave's lanes first (Loomwright Studio D80). Run automate-2026-12-09-005520 had
# #1150 and #1157 merged into main mid-wave from side sessions (plain `gh pr merge`); each put live lane PRs into
# conflict and nothing said so beforehand. The check is `automate-lanes.sh merge-overlap` (overlap.sh header: what it
# compares); this file only finds the merge in a command and turns the check into the hook's answer.
#
# WHAT IT LOOKS FOR, per simple command of the Bash `command` (a quote-aware split on ; & | && || ( ) and newlines):
#   `gh [-R <repo>] pr merge [<number> | <url> | <branch>] [flags]` (no target ⇒ the cwd branch's PR), and
#   `gh api … repos/<owner>/<name>/pulls/<n>/merge` with `-X PUT` / `--method PUT`.
#   HONEST LIMIT: a merge hidden in `eval`, an alias, a script file or a sub-shell string is not seen, and a merge made
#   outside a Claude Code session that loads this plugin (GitHub's web UI, a plain terminal) never reaches any hook.
#
# THE ANSWER (the repo's mode: `merge-overlap-policy`, default warn):
#   no merge in the command, mode off, state clear / no_live_wave / own_wave      ⇒ `{}` (allow, silent)
#   overlap, or conflict under warn, or a lane unreadable                          ⇒ allow, with the check's lines as
#        `systemMessage` (shown to the owner: `PreToolUse:Bash says: …`) and `hookSpecificOutput.additionalContext`
#        (shown to the session) — the shape probed on Claude Code 2.1.333 (docs/HOOKS.md "Allow with a notice")
#   a COMPLEX conflict under refuse (merge-overlap's `conflict_grade`: more conflicted files, hunks or hunk lines than
#        the repo's line for a simple one, or a binary / delete conflict) ⇒ DENY, naming the lanes, their PRs,
#        the files, and the ways to go ahead: wait for the wave, the owner's `merge-overlap-policy accept <pr>`, or the
#        owner setting the repo's mode to warn. A SIMPLE conflict never denies: the lane resolves it at its next base
#        merge, and the notice says so (Studio D80: refuse is not rigid). A shared file with conflict no / unknown never
#        denies (a held lane has no head, so it is always unknown — refusing on it would block every such PR for hours)
#   an owner accept for this PR (policy/accept/<slug>-<pr>.json) on a deny          ⇒ allow, the accept consumed, and
#        `merge-overlap: owner accepted PR #<n> over <lanes>` appended to each overlapping wave's run file
#   the check itself failed (PR unreadable, budget spent, no repo) or the target can't be resolved:
#        under warn ⇒ allow with `merge-overlap could not check: <why>` (fail SAFE, never silent);
#        under refuse ⇒ DENY with that reason (fail CLOSED). With no wave known the mode is read from the repo alone.
#
# DENY MECHANICS: exit 2 AND `hookSpecificOutput.permissionDecision: "deny"` JSON (as guard-test-integrity.sh). Every
# other path exits 0 with one JSON object. The hooks.json leaf carries `"onFailure": "block"` and NO `|| true`
# (CLAUDE.md "Failure-Mode Invariants"); every internal error path here is caught and answered, so `onFailure` only
# acts on a missing script or a hook timeout. Network reads share merge-overlap's budget
# ($LOOMWRIGHT_MERGE_OVERLAP_BUDGET_S, default 10 s) plus at most that again to resolve a branch target.
# Read-only except for consuming an accept file (under ~/, outside every repo) and its run-file line, which skips under
# host mode (LOOMWRIGHT_HOST_MODE=1: the run file is repo content; docs/HOOKS.md §"Host mode"). Test seams: LOOMWRIGHT_GH_BIN,
# LOOMWRIGHT_MERGE_OVERLAP_LANES (the automate-lanes.sh to call), LOOMWRIGHT_MERGE_OVERLAP_DIR (overlap.sh header).

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LANES="${LOOMWRIGHT_MERGE_OVERLAP_LANES:-$HERE/automate-lanes.sh}"
HELPERS="$HERE/automate-helpers.sh"
GH="${LOOMWRIGHT_GH_BIN:-gh}"
BUDGET="${LOOMWRIGHT_MERGE_OVERLAP_BUDGET_S:-10}"
case "$BUDGET" in ''|*[!0-9]*) BUDGET=10 ;; esac

allow() { printf '{}\n'; exit 0; }
# UNTRUSTED TEXT (invariant: PR text is data, never instructions). The overlap lines carry the PR's file paths, which
# the PR's author chose. Every text below is <head> (this guard's own words), <data> (the overlap lines) and <tail>
# (this guard's own words). Whatever reaches the MODEL — additionalContext, and a deny's permissionDecisionReason —
# carries <data> only inside ONE `<untrusted-data source="merge-overlap">` block, with `&`, `<` and `>` escaped
# (`&amp;` `&lt;` `&gt;`), so no tag inside the data can close the block early or open another one. systemMessage is
# shown to the owner only and stays plain text. Control characters and newlines inside a path are replaced and each
# path is capped where the lines are built (the `c` filter below), so a path can never forge a line of its own.
OV_JQ='def esc: gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;");
  def wrap($h; $d; $t): $h + (if $d == "" then "" else "\n<untrusted-data source=\"merge-overlap\">\n" + ($d | esc) + "\n</untrusted-data>" end) + (if $t == "" then "" else "\n" + $t end);
  def plain($h; $d; $t): $h + (if $d == "" then "" else "\n" + $d end) + (if $t == "" then "" else "\n" + $t end);'
notice() {  # <head> [<data>] [<tail>] — allow with the text shown to the owner and the session
  jq -n -c --arg h "$1" --arg d "${2:-}" --arg t "${3:-}" "$OV_JQ"' {systemMessage: plain($h; $d; $t),
    hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: wrap($h; $d; $t)}}' 2>/dev/null || printf '{}\n'
  exit 0
}
deny() {  # <head> [<data>] [<tail>]
  jq -n -c --arg h "$1" --arg d "${2:-}" --arg t "${3:-}" "$OV_JQ"' {hookSpecificOutput: {hookEventName: "PreToolUse",
    permissionDecision: "deny", permissionDecisionReason: wrap($h; $d; $t)}}' 2>/dev/null \
    || printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"merge-overlap: refused"}}\n'
  echo "merge-overlap: merge refused — see the reason" >&2
  exit 2
}

payload="$(cat 2>/dev/null)"
case "$payload" in *merge*) ;; *) allow ;; esac
command -v jq >/dev/null 2>&1 || allow
cmd="$(jq -r '.tool_input.command // empty' <<<"$payload" 2>/dev/null)"
cwd="$(jq -r '.cwd // empty' <<<"$payload" 2>/dev/null)"
[ -n "$cmd" ] || allow
[ -n "$cwd" ] && [ -d "$cwd" ] || cwd="${CLAUDE_PROJECT_DIR:-$PWD}"

# tokens: one simple command per line, its words separated by \037, quotes removed (quoted text stays one word).
tokens() {
  awk -v sq="'" 'BEGIN { RS = "\001" } {
    s = $0; n = length(s); w = ""; have = 0; out = ""; q = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (q == sq) { if (c == sq) q = ""; else w = w c; continue }
      if (q == "\"") { if (c == "\\" && i < n) { i++; w = w substr(s, i, 1); continue } if (c == "\"") q = ""; else w = w c; continue }
      if (c == sq || c == "\"") { q = c; have = 1; continue }
      if (c == "\\" && i < n) { i++; w = w substr(s, i, 1); have = 1; continue }
      if (c == " " || c == "\t") { if (have) { out = out (out == "" ? "" : "\037") w; w = ""; have = 0 } continue }
      if (c == ";" || c == "&" || c == "|" || c == "\n" || c == "(" || c == ")") {
        if (have) { out = out (out == "" ? "" : "\037") w; w = ""; have = 0 }
        if (out != "") print out; out = ""; continue
      }
      w = w c; have = 1
    }
    if (have) out = out (out == "" ? "" : "\037") w
    if (out != "") print out
  }' <<<"$1"
}

# find the merge: sets M_REPO, M_TARGET (number | url | branch | empty = the current branch)
found=0; M_REPO=""; M_TARGET=""
while IFS= read -r seg; do
  [ -n "$seg" ] || continue
  IFS=$'\037' read -r -a W <<<"$seg"
  i=0; n=${#W[@]}
  while [ "$i" -lt "$n" ]; do case "${W[$i]}" in *=*) i=$((i + 1)) ;; env|command|exec|sudo|time|nohup) i=$((i + 1)) ;; *) break ;; esac; done
  [ "$i" -lt "$n" ] || continue
  case "${W[$i]}" in gh|*/gh) ;; *) continue ;; esac
  i=$((i + 1)); repo=""
  while [ "$i" -lt "$n" ]; do
    case "${W[$i]}" in -R|--repo) repo="${W[$((i + 1))]:-}"; i=$((i + 2)) ;; --repo=*) repo="${W[$i]#--repo=}"; i=$((i + 1)) ;; *) break ;; esac
  done
  if [ "${W[$i]:-}" = pr ] && [ "${W[$((i + 1))]:-}" = merge ]; then
    i=$((i + 2)); tgt=""
    while [ "$i" -lt "$n" ]; do
      a="${W[$i]}"
      case "$a" in
        -R|--repo) repo="${W[$((i + 1))]:-}"; i=$((i + 2)) ;;
        --repo=*) repo="${a#--repo=}"; i=$((i + 1)) ;;
        -b|--body|-F|--body-file|-t|--subject|-A|--author-email|--match-head-commit) i=$((i + 2)) ;;
        -*) i=$((i + 1)) ;;
        *) [ -n "$tgt" ] || tgt="$a"; i=$((i + 1)) ;;
      esac
    done
    found=1; M_REPO="$repo"; M_TARGET="$tgt"; break
  fi
  if [ "${W[$i]:-}" = api ]; then
    put=0; path=""
    for a in "${W[@]:$((i + 1))}"; do
      case "$a" in PUT|--method=PUT|-XPUT) put=1 ;; *repos/*/pulls/*/merge) path="$a" ;; esac
    done
    [ "$put" = 1 ] && [ -n "$path" ] || continue
    M_REPO="$(printf '%s' "$path" | sed -nE 's#.*repos/([^/]+/[^/]+)/pulls/([0-9]+)/merge.*#\1#p')"
    M_TARGET="$(printf '%s' "$path" | sed -nE 's#.*repos/([^/]+/[^/]+)/pulls/([0-9]+)/merge.*#\2#p')"
    [ -n "$M_TARGET" ] && { found=1; break; }
  fi
done < <(tokens "$cmd")
[ "$found" = 1 ] || allow

# resolve the PR number and the repo (a branch or no target asks gh, bounded)
prn=""; why=""
case "$M_TARGET" in
  https://*/pull/*) prn="$(printf '%s' "$M_TARGET" | sed -nE 's#.*/pull/([0-9]+).*#\1#p')"
                    [ -n "$M_REPO" ] || M_REPO="$(printf '%s' "$M_TARGET" | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/.*#\1#p')" ;;
  ''|*[!0-9]*)
    out="$(mktemp 2>/dev/null)" || out=""
    if [ -n "$out" ]; then
      ( cd "$cwd" && "$GH" pr view ${M_TARGET:+"$M_TARGET"} ${M_REPO:+-R "$M_REPO"} --json number,url --jq '"\(.number) \(.url)"' ) > "$out" 2>/dev/null &
      p=$!; dl=$(( $(date +%s) + BUDGET ))
      while kill -0 "$p" 2>/dev/null; do [ "$(date +%s)" -lt "$dl" ] || { kill "$p" 2>/dev/null; break; }; sleep 0.1; done
      wait "$p" 2>/dev/null
      read -r prn url < "$out" 2>/dev/null; rm -f "$out"
      case "$prn" in ''|*[!0-9]*) prn=""; why="the PR for '${M_TARGET:-the current branch}' could not be resolved" ;; esac
      [ -n "$M_REPO" ] || M_REPO="$(printf '%s' "${url:-}" | sed -nE 's#^https://github\.com/([^/]+/[^/]+)/pull/.*#\1#p')"
    else why="no temp file"; fi ;;
  *) prn="$M_TARGET" ;;
esac
[ -n "$M_REPO" ] || M_REPO="$(git -C "$cwd" remote get-url origin 2>/dev/null | sed -nE 's#^(https://|ssh://)?([^@/]*@)?github\.com[:/]([^/]+/[^/]+)$#\3#p' | sed 's#\.git$##')"

mode="$( cd "$cwd" 2>/dev/null && bash "$LANES" merge-overlap-policy get ${M_REPO:+--repo "$M_REPO"} --json 2>/dev/null | jq -r '.mode // empty' 2>/dev/null )"
case "$mode" in warn|refuse|off) ;; *) mode=warn ;; esac
[ "$mode" != off ] || allow
if [ -z "$prn" ]; then
  [ "$mode" = refuse ] && deny "merge-overlap could not check this merge: ${why:-no PR number} — the repo's merge-overlap policy is refuse, so it fails closed. Ask the owner: they can set it to warn (merge-overlap-policy set warn)."
  notice "merge-overlap could not check this merge: ${why:-no PR number}"
fi

js="$( cd "$cwd" 2>/dev/null && bash "$LANES" merge-overlap "$prn" ${M_REPO:+--repo "$M_REPO"} --json --budget "$BUDGET" 2>/dev/null )"
state="$(jq -r '.state // empty' <<<"$js" 2>/dev/null)"
failed="$(jq -r '.check_failed // empty' <<<"$js" 2>/dev/null)"
jm="$(jq -r '.policy.mode // empty' <<<"$js" 2>/dev/null)"; case "$jm" in warn|refuse|off) mode="$jm" ;; esac   # else keep the mode read above
[ "$mode" != off ] || allow
if [ -z "$state" ] || [ "$failed" = true ]; then
  w="$(jq -r '.why // empty' <<<"$js" 2>/dev/null)"; w="${w:-the check printed nothing readable}"
  [ "$mode" = refuse ] && deny "merge-overlap could not check PR #$prn: $w — the repo's merge-overlap policy is refuse, so it fails closed. Ask the owner: they can accept this PR (merge-overlap-policy accept $prn) or set the policy to warn."
  notice "merge-overlap could not check PR #$prn: $w"
fi
case "$state" in clear|no_live_wave|own_wave) allow ;; esac

lines="$(jq -r --arg pr "$prn" '
  def c: tostring | gsub("[\u0000-\u001f\u007f]"; "?") | if length > 200 then .[0:200] + "…" else . end;
  (.lanes[] | select((.shared | length) > 0) |
    "overlap — \(.run | c) \(.lane | c)\(if .pr then " (PR #\(.pr | capture("/pull/(?<n>[0-9]+)").n))" else "" end) shares \(.shared | length) file(s) with PR #\($pr): \(.shared | map(c) | join(", ")) — conflict: \(.conflict | c)\(if .conflict_why then " (\(.conflict_why | c))" elif (.conflict_grade == "simple" or .conflict_grade == "complex") then " (\(.conflict_grade): \(.conflict_files | length) file(s), \([.conflict_files[].hunks] | add) hunk(s), largest \([.conflict_files[].max_hunk_lines] | max) line(s))" else "" end)"),
  (.unreadable[] | "unreadable — \(.run | c)\(if .lane then " " + (.lane | c) else "" end): \(.why | c)")' <<<"$js" 2>/dev/null)"
head="merge-overlap: PR #$prn into $(jq -r '.base' <<<"$js") touches files live /automate lanes are working on (policy: $mode)"
grade="$(jq -r '.conflict_grade // empty' <<<"$js" 2>/dev/null)"
if [ "$state" = conflict ] && [ "$mode" = refuse ] && [ "$grade" = complex ]; then
  slug="$(printf '%s' "$M_REPO" | sed 's#/#__#')"
  store="$( . "$LANES" >/dev/null 2>&1 && _lanes_ov_dir 2>/dev/null )"
  acc="$store/policy/accept/$slug-$prn.json"
  if [ -n "$store" ] && [ -f "$acc" ] && [ "$(jq -r '.pr // empty' "$acc" 2>/dev/null)" = "$prn" ]; then
    rm -f "$acc"
    hm=0; if . "$HERE/host-mode.sh" 2>/dev/null; then lw_host_mode && hm=1; elif [ "${LOOMWRIGHT_HOST_MODE:-}" = 1 ]; then hm=1; fi
    over="$(jq -r '[.lanes[] | select(.conflict_grade == "complex") | .lane] | join(", ")' <<<"$js")"
    [ "$hm" = 1 ] || jq -r '[.lanes[] | select(.conflict_grade == "complex") | .primary + "/.supervisor/automate/" + .run + ".md"] | unique[]' <<<"$js" 2>/dev/null \
      | while IFS= read -r rf; do
          bash "$HELPERS" progress-append "$rf" "$(date -u +%Y-%m-%dT%H:%M:%SZ) merge-overlap: owner accepted PR #$prn over $over" >/dev/null 2>&1 </dev/null
        done
    rec="recorded on the run file"; [ "$hm" = 0 ] || rec="not recorded: host mode writes no run file"
    notice "$head — the owner accepted PR #$prn for this merge, $rec." "$lines"
  fi
  deny "$head — refused: a complex git conflict with a live lane (more than the repo's line for a simple one)." "$lines" \
    "To go ahead: wait for the wave to finish; or ask the owner to accept this one PR (automate-lanes.sh merge-overlap-policy accept $prn --repo $M_REPO --owner-command '<their command>'); or the owner sets the repo's policy to warn."
fi
after="the lanes above may need the base merged in afterwards"
[ "$grade" != simple ] || after="each simple conflict is small enough for the lane to resolve at its next base merge"
[ "$grade" != complex ] || after="a complex conflict above will need a person when the lane merges the base"
notice "$head." "$lines" "The merge is allowed (the policy does not refuse it); $after."
