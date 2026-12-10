#!/usr/bin/env bash
# checks-rollup.sh — sourced library (and a small CLI). The ONE judgement of a PR's WHOLE check rollup and
# the ONE reader of the owner's `ignore_checks` exceptions, for every reader that decides READY on it: the
# drain (review-heal-next-step.sh), wait-for-checks.sh (--all-checks), the --auto-merge gate's condition 5
# (automate-helpers.sh gate-eval) and the /automate GATE step's READY-park re-read (automate-next-step.sh,
# through the CLI form). READY means no check at the head is failing or still running — required or not —
# except a check the owner names in `.supervisor/config.json` `ignore_checks`. Restating the state table or
# the ignore rule in a caller lets it drift, so a caller sources this file instead.
#
# checks_rollup_ignore_list <jq_bin> <root> — prints the `ignore_checks` array of <root>/.supervisor/config.json
#   as compact JSON (de-duplicated, first occurrence kept) and returns 0. A missing or non-JSON file, or no
#   key, prints `[]` (nothing ignored) and returns 0. A MALFORMED key (not an array of check names — strings
#   with a non-space character and no control character) prints `[]` — nothing is ignored, fail toward
#   judging, never toward ignoring — writes the advisory line $CHECKS_ROLLUP_IGNORE_MALFORMED to stderr and
#   returns 1, so a caller can carry that line wherever it reports advisories.
#
# checks_rollup_judge <jq_bin> <rollup_json> <ignore_json> [<never_ignore_json>] — judges every entry of a
#   `gh pr view --json statusCheckRollup` array (CheckRun {name,status,conclusion} and StatusContext
#   {context,state} alike) and prints ONE compact JSON object:
#     {"verdict":"green|red|pending|unreadable","red":[{"name":…,"detailsUrl":…}],"pending":[names],
#      "ignored":[names],"judged":[names]}
#   Per entry: pending = a status other than COMPLETED (QUEUED, IN_PROGRESS, WAITING, …), a PENDING/EXPECTED
#   state, or no status/state/conclusion at all; green = every set conclusion/state field is a green value
#   (conclusion SUCCESS/NEUTRAL/SKIPPED, state SUCCESS) and one is set; anything else (FAILURE, TIMED_OUT,
#   CANCELLED, ACTION_REQUIRED, ERROR, STARTUP_FAILURE, a COMPLETED run with no conclusion) is red. A name
#   in <ignore_json> is skipped and listed in `ignored` — unless it is in <never_ignore_json> (a caller's
#   REQUIRED set: an exception widens nothing and never narrows what is required). Names are de-duplicated
#   in rollup order, and EVERY entry of a name counts — one red entry makes its name red — with one
#   exception: an entry SUPERSEDED by a sequential re-run is not judged. Entry A is superseded only when
#   another entry B carries the SAME (`workflowName`, name) pair (a StatusContext has no workflowName: "")
#   and B started strictly after A started AND at or after A completed (A.completedAt <= B.startedAt; gh's
#   zero time `0001-…` counts as no timestamp). So a distinct check that shares a name (a `build` job in
#   two workflows), two overlapping runs of one workflow (its push and pull_request runs) and any entry
#   without the timestamps all count. `gh pr view --json statusCheckRollup` returns workflowName,
#   startedAt and completedAt on every CheckRun, so every caller's read already carries them.
#   An entry with no name is not judged. Verdict
#   precedence: red > pending > green. A rollup or list that is not a JSON array (an unreadable read) prints
#   verdict `unreadable` with empty lists. Return code = the verdict: 0 green, 1 red, 2 pending, 3 unreadable.
#
# checks_rollup_lines <jq_bin> — stdin: one judgement object. Prints its line form, the verdict LAST:
#   `ignored: <name>` (each), `red: <name>` (each), `pending: <name>` (each), `verdict: <verdict>`.
#
# CLI: bash checks-rollup.sh head <pr_url> [--sha <sha>] [--root <dir>] [--never-ignore <json>] — one
#   `${LOOMWRIGHT_GH_BIN:-gh} pr view <pr> --json headRefOid,statusCheckRollup` read, judged with <dir>'s
#   ignore_checks and a never-ignore set of REQUIRED checks, as every other caller judges: an exception never
#   drops a required check. --never-ignore <json> (a JSON array of names) is that set as given; without it,
#   and only when ignore_checks actually skipped a check at the head, the CLI DISCOVERS it the drain's way —
#   `drain-gh-read.sh required-checks` (classic protection ∪ active rulesets) on the PR's base
#   (`pr view <pr> --json baseRefName,url`), and where that read leaves no list (required-checks-named.sh
#   `required_read_no_list`) <dir>'s config `required_checks` named set. A verified no-list read (gh's 404 or
#   the paid-plan refusal) with no named set is the empty set. Any other outcome — a failed base read, an
#   unreadable protection or ruleset read, a malformed `required_checks` — cannot say which checks are
#   required, so NOTHING is ignored (fail toward judging) and the advisory line
#   `$CHECKS_ROLLUP_REQUIRED_UNREAD (<why>)` is printed. Prints, in order: the malformed advisory line (only
#   when the key is malformed) or that required-unreadable line, the checks_rollup_lines output, or for an
#   unreadable read `reason: <why>` then `verdict: unreadable`. The verdict is ALWAYS the last line.
#   Exit = the verdict's return code (0 green, 1 red, 2 pending, 3 unreadable — a failed read, a rollup that
#   is not an array, or a head other than --sha: never green); 2 is also a usage error (nothing on stdout, a
#   reason on stderr). bash 3.2 + BSD + jq.

CHECKS_ROLLUP_IGNORE_MALFORMED='ignore_checks_malformed — .supervisor/config.json ignore_checks must be an array of non-empty check names; nothing ignored'
CHECKS_ROLLUP_REQUIRED_UNREAD='ignore_checks_unapplied — the required checks could not be read, so an exception could drop one; nothing ignored'

checks_rollup_ignore_list() {
  local v
  v="$("$1" -c 'if type == "object" and has("ignore_checks") then .ignore_checks else empty end' \
      "$2/.supervisor/config.json" 2>/dev/null)" || { printf '[]\n'; return 0; }
  [ -n "$v" ] || { printf '[]\n'; return 0; }
  v="$(printf '%s' "$v" | "$1" -ce 'if type == "array"
      and all(.[]; type == "string" and test("\\S") and (explode | any(.[]; . < 32 or . == 127) | not))
    then reduce .[] as $n ([]; if index($n) then . else . + [$n] end) else empty end' 2>/dev/null)"
  if [ -z "$v" ]; then
    printf '[]\n'
    printf '%s\n' "$CHECKS_ROLLUP_IGNORE_MALFORMED" >&2
    return 1
  fi
  printf '%s\n' "$v"
}

checks_rollup_judge() {
  local out
  out="$(printf '%s' "$2" | "$1" -c --argjson ig "$3" --argjson keep "${4:-[]}" '
    def up($k): ((.[$k] // "") | if type == "string" then ascii_upcase else tostring end);
    def state: up("status") as $st | up("state") as $sa | up("conclusion") as $co
      | if ($st != "" and $st != "COMPLETED") or $sa == "PENDING" or $sa == "EXPECTED"
           or ($st + $sa + $co) == "" then "pending"
        elif ($co == "" or ($co | IN("SUCCESS", "NEUTRAL", "SKIPPED"))) and ($sa == "" or $sa == "SUCCESS")
           and ($co + $sa) != "" then "green"
        else "red" end;
    def dedup: reduce .[] as $n ([]; if index($n) then . else . + [$n] end);
    def tsv($k): ((.[$k] // "") | tostring) as $v | if $v == "" or ($v | startswith("0001-")) then "" else $v end;
    if type != "array" or ($ig | type) != "array" or ($keep | type) != "array" then error("not an array") else . end
    | [.[] | select(type == "object") | {name: (.name // .context // "" | tostring),
         wf: (.workflowName // "" | tostring), detailsUrl: (.detailsUrl // .targetUrl // "" | tostring),
         s: state, st: tsv("startedAt"), ct: tsv("completedAt")} | select(.name != "")] as $rows
    | [$rows[] | select(.name as $n | ($ig | index($n)) != null and ($keep | index($n)) == null)] as $skip
    | [$rows[] | select(.name as $n | $skip | map(.name) | index($n) | not)] as $all
    # superseded = a sequential re-run of the SAME (workflowName, name): another entry of that pair started
    # strictly later, at or after this one completed. A distinct check sharing the name (another workflow), an
    # overlapping run (push + pull_request) or an untimed entry is never superseded: it counts
    | ($all | to_entries) as $ix
    | [$ix[] | .key as $i | .value as $e
       | select(any($ix[]; .key != $i and .value.wf == $e.wf and .value.name == $e.name
           and .value.st != "" and $e.ct != "" and $e.ct <= .value.st and $e.st < .value.st) | not)
       | .value] as $j
    | ([$j[] | select(.s == "red")] | reduce .[] as $r ([]; if map(.name) | index($r.name) then . else . + [{name: $r.name, detailsUrl: $r.detailsUrl}] end)) as $red
    | ([$j[] | select(.s == "pending") | .name] | dedup | map(select(. as $n | $red | map(.name) | index($n) | not))) as $pend
    | {verdict: (if ($red | length) > 0 then "red" elif ($pend | length) > 0 then "pending" else "green" end),
       red: $red, pending: $pend, ignored: ([$skip[].name] | dedup), judged: ([$j[].name] | dedup)}' 2>/dev/null)"
  [ -n "$out" ] || out='{"verdict":"unreadable","red":[],"pending":[],"ignored":[],"judged":[]}'
  printf '%s\n' "$out"
  case "$(printf '%s' "$out" | "$1" -r '.verdict' 2>/dev/null)" in
    green) return 0 ;; red) return 1 ;; pending) return 2 ;; *) return 3 ;;
  esac
}

checks_rollup_lines() {
  # each list in its own parenthesised pipe: an unparenthesised `… as $n |` would scope over the rest, and an
  # empty list would then print nothing at all — not even the verdict
  "$1" -r '((.ignored // [])[] | "ignored: " + .),
    ((.red // [])[] | "red: " + .name), ((.pending // [])[] | "pending: " + .),
    "verdict: " + (.verdict // "unreadable")' 2>/dev/null || printf 'verdict: unreadable\n'
}

# ---- CLI ---------------------------------------------------------------------------------------------
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -u
  cr_jq="${JQ:-jq}"
  cr_gh="${LOOMWRIGHT_GH_BIN:-gh}"
  cr_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  cr_usage="usage: checks-rollup.sh head <pr_url> [--sha <sha>] [--root <dir>] [--never-ignore <json array>]"
  cr_die2() { printf 'checks-rollup: %s\n' "$1" >&2; exit 2; }
  [ "${1:-}" = head ] || cr_die2 "$cr_usage"
  shift
  cr_pr=""; cr_sha=""; cr_root="."; cr_keep=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --sha) [ "$#" -ge 2 ] && [ -n "$2" ] || cr_die2 "--sha needs a value"; cr_sha="$2"; shift 2 ;;
      --root) [ "$#" -ge 2 ] && [ -n "$2" ] || cr_die2 "--root needs a value"; cr_root="$2"; shift 2 ;;
      --never-ignore) [ "$#" -ge 2 ] && [ -n "$2" ] || cr_die2 "--never-ignore needs a value"; cr_keep="$2"; shift 2 ;;
      -*) cr_die2 "unknown option '$1'" ;;
      *) [ -z "$cr_pr" ] || cr_die2 "one PR URL only"; cr_pr="$1"; shift ;;
    esac
  done
  [ -n "$cr_pr" ] || cr_die2 "$cr_usage"
  command -v "$cr_jq" >/dev/null 2>&1 || { printf 'reason: jq not on PATH\nverdict: unreadable\n'; exit 3; }
  if [ -n "$cr_keep" ]; then
    cr_keep="$(printf '%s' "$cr_keep" | "$cr_jq" -ce 'if type == "array" and all(.[]; type == "string") then . else empty end' 2>/dev/null)" \
      && [ -n "$cr_keep" ] || cr_die2 "--never-ignore must be a JSON array of check names"
  fi

  # cr_required — the DISCOVERED required set (see the header): prints it as a JSON array and returns 0, or
  # prints why it could not be read and returns 1. Reuses the drain's discovery (drain-gh-read.sh, the named-set
  # library): never a third copy of it.
  cr_required() {
    local view base url slug out err errf rc=0 v ruleset_fail=0 verified=0 nrc=0
    . "$cr_dir/required-checks-named.sh" 2>/dev/null && . "$cr_dir/required-checks-rulesets.sh" 2>/dev/null \
      || { echo "required-check libraries missing"; return 1; }
    view="$("$cr_gh" pr view "$cr_pr" --json baseRefName,url </dev/null 2>/dev/null)" || { echo "gh pr view baseRefName failed"; return 1; }
    base="$(printf '%s' "$view" | "$cr_jq" -r '.baseRefName // empty' 2>/dev/null)"
    url="$(printf '%s' "$view" | "$cr_jq" -r '.url // empty' 2>/dev/null)"
    slug="$(printf '%s' "$url" | sed -n -E 's#^https?://[^/]+/([^/]+/[^/]+)/pull/[0-9]+.*$#\1#p')"
    [ -n "$base" ] && [ -n "$slug" ] || { echo "PR base or repository unreadable"; return 1; }
    errf="$(mktemp 2>/dev/null)" || { echo "mktemp failed"; return 1; }
    out="$(GH="$cr_gh" JQ="$cr_jq" bash "$cr_dir/drain-gh-read.sh" required-checks "$slug" "$base" </dev/null 2>"$errf")" || rc=$?
    err="$(cat "$errf" 2>/dev/null)"; rm -f "$errf"
    if [ "$rc" -eq 0 ]; then
      v="$(printf '%s' "$out" | "$cr_jq" -c '((.contexts // []) + [(.checks // [])[] | .context]) | map(select(type == "string")) | unique' 2>/dev/null)"
      [ -n "$v" ] || { echo "required-checks body unreadable"; return 1; }
      printf '%s\n' "$v"; return 0
    fi
    case "$err" in *"ruleset read failed"*) ruleset_fail=1 ;; esac
    if [ "$ruleset_fail" -eq 0 ] && { [ "$(gh_http_status "$err")" = 404 ] || protection_paid_plan_refusal "$out $err"; }; then
      verified=1
    fi
    # where the read left no list, the config's named set stands in — the drain's `named` mode
    if required_read_no_list "$out $err"; then
      v="$("$cr_jq" -c 'if type == "object" and has("required_checks") then .required_checks else empty end' \
          "$cr_root/.supervisor/config.json" 2>/dev/null)" || v=""
      if [ -n "$v" ]; then
        v="$(printf '%s' "$v" | named_required_valid "$cr_jq")" || nrc=1
        [ "$nrc" -eq 0 ] && [ -n "$v" ] || { echo "required_checks malformed"; return 1; }
        printf '%s\n' "$v"; return 0
      fi
    fi
    [ "$verified" -eq 1 ] && { printf '[]\n'; return 0; }
    echo "required-checks read failed"; return 1
  }

  # a non-zero reader ignores NOTHING whatever it printed (fail toward judging, in every caller)
  cr_ig="$(checks_rollup_ignore_list "$cr_jq" "$cr_root" 2>/dev/null)" \
    || { cr_ig='[]'; printf '%s\n' "$CHECKS_ROLLUP_IGNORE_MALFORMED"; }
  cr_view="$("${LOOMWRIGHT_GH_BIN:-gh}" pr view "$cr_pr" --json headRefOid,statusCheckRollup </dev/null 2>/dev/null)" \
    || { printf 'reason: gh pr view failed\nverdict: unreadable\n'; exit 3; }
  cr_head="$(printf '%s' "$cr_view" | "$cr_jq" -r '.headRefOid // empty' 2>/dev/null)"
  if [ -n "$cr_sha" ] && [ "$cr_head" != "$cr_sha" ]; then
    printf 'reason: sha_mismatch head=%s\nverdict: unreadable\n' "${cr_head:-unknown}"; exit 3
  fi
  cr_roll="$(printf '%s' "$cr_view" | "$cr_jq" -c '.statusCheckRollup | if type == "array" then . else error("no rollup") end' 2>/dev/null)" \
    || { printf 'reason: statusCheckRollup unreadable\nverdict: unreadable\n'; exit 3; }
  if [ -n "$cr_keep" ]; then
    cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" "$cr_ig" "$cr_keep")"; cr_rc=$?
  else
    cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" "$cr_ig")"; cr_rc=$?
    # an exception skipped a check: judge again with the discovered required set as never-ignore, or — when it
    # cannot be read — with nothing ignored. No skip, no extra read.
    if [ -n "$(printf '%s' "$cr_j" | "$cr_jq" -r '(.ignored // [])[]' 2>/dev/null)" ]; then
      if cr_keep="$(cr_required)"; then
        cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" "$cr_ig" "$cr_keep")"; cr_rc=$?
      else
        printf '%s (%s)\n' "$CHECKS_ROLLUP_REQUIRED_UNREAD" "$cr_keep"
        cr_j="$(checks_rollup_judge "$cr_jq" "$cr_roll" '[]')"; cr_rc=$?
      fi
    fi
  fi
  printf '%s' "$cr_j" | checks_rollup_lines "$cr_jq"
  exit "$cr_rc"
fi
