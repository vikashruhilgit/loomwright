#!/usr/bin/env bash
# replay-eval.sh — score the trusted-merge gate's replay verdicts against what happened after merge.
#
# ADVISORY / LOCAL / READ-ONLY. It selects the current repo's merged PRs (GET-only `gh` reads), replays each
# one through the gate's own replay mode (`automate-helpers.sh merge-verdict <url> --replay --root <clone>`)
# in a throwaway independent clone, labels each with the ONE post-merge labeler (outcome-label.sh, sourced),
# and prints a confusion matrix with its coverage. It never evaluates a gate condition itself, never posts,
# comments, merges or sends telemetry, writes nothing outside <project>/.supervisor/eval/ and its own temp dir,
# never runs in CI, and ALWAYS exits 0. Result contract: docs/result-schemas/replay-eval-result.md.
#
# USAGE
#   replay-eval.sh [--since <YYYY-MM-DD>] [--limit N] [--window-days D] [--now <epoch>] [--no-record]
#                  [--project <dir>]
#     --since <date>     only PRs merged on or after this date (a `merged:>=<date>` search on the list read)
#     --limit N          how many merged PRs to read (default 50; 1..1000)
#     --window-days D    the label's window after landing (default 14), passed to outcome-label.sh
#     --now <epoch>      "as of" time for the label (default: the current time); a fixed value reproduces a run
#     --no-record        write nothing (neither the verdict cache nor the trend line)
#     --project <dir>    the checkout to evaluate (default: the git top-level of the current directory)
#   Output: a short human report, then exactly ONE line `REPLAY_EVAL_RESULT: {…}` (jq-built). Exit 0 always.
#
# STEPS
#   1. Refuse first: CI or GITHUB_ACTIONS non-empty ⇒ status refused_ci, before any `gh` call or clone.
#   2. Base: resolve-base-branch.sh --repo <project> (the ONE resolver). Labels read the base's first-parent
#      history at refs/remotes/origin/<base> when that ref exists, else refs/heads/<base>.
#   3. Select: ONE `gh pr list --state merged --limit N --json number,url,mergeCommit,mergedAt,baseRefName,
#      headRefOid` (plus `--search merged:>=<date>` with --since), run in <project>, newest merge first. A PR
#      merged into another base is counted other_base and neither labelled nor replayed.
#   4. Label: ol_label_pr from outcome-label.sh with --merge-sha = the PR's mergeCommit. Recomputed every run
#      (git only), so a pending label resolves by itself without a new replay.
#   5. Verdict: the cache record for (repo, pr, head sha, plugin version, helpers_hash, risk_policy_hash) when one
#      exists; else a replay in a fresh clone: `git init` + `remote add origin file://<project>` + a full fetch
#      of the merge commit and the head (the lens-run.sh independent-sandbox idiom, never `git worktree add`). A head the
#      project's object store does not hold is fetched read-only as `refs/pull/<N>/head` from the project's
#      `origin` URL; no head ⇒ unscorable/head_unavailable. The clone's head is checked out detached, its origin
#      URL set to the project's own (removed when the project has none) so the slug-keyed automation profile —
#      condition 6's owner risk_paths — resolves as it does for the live gate, and its origin/HEAD pointed at the
#      base so condition 2 resolves the same base today, locally. After its own fetches the clone's LOCAL config
#      sets `protocol.allow never` AND `protocol.<name>.allow never` for file, git, ssh, http, https, ftp, ftps and
#      ext (git reads the per-protocol key first, and a local key beats the same key in the user's global or
#      system config), and merge-verdict runs with GIT_ALLOW_PROTOCOL, GIT_CONFIG_PARAMETERS and GIT_CONFIG_COUNT
#      cleared (each would outrank local config), so no transport can reach any remote.
#      merge-verdict exiting non-zero, or printing anything but one JSON object with a known replay_conclusion
#      ⇒ unscorable/verdict_unreadable. Every clone is removed after its replay and by the EXIT trap.
#   6. Score (in jq): would_block predicts bad, would_pass good; bad = reverted | follow_up_fix, good = stayed.
#      A PR that is other_base, unscorable, unknown or pending lands in coverage, never in a cell.
#   7. Record (best-effort, the run-eval.sh convention; skipped by --no-record and on any non-ok status):
#      new cache records to <project>/.supervisor/eval/replay-prs.jsonl, one trend line to
#      <project>/.supervisor/eval/replay-results.jsonl. Neither path is in meta-sync's managed set.
#
# CACHE KEY. helpers_hash is ONE `git hash-object` over, in LC_ALL=C sorted path order, the resolved helpers
#   dispatcher, every automate-helpers.d/*.sh beside it, and every other *.sh in its directory except test-*.sh,
#   outcome-label.sh and replay-eval.sh (this eval's own files, which never change a verdict). risk_policy_hash
#   is ONE `git hash-object` over what the helpers' own automation-profile.sh prints for `get <project>
#   risk_paths --value` (stdout + stderr: the owner's risk policy, or the advisory that means the built-in
#   heuristic), so an edit to the user-scope profile's risk_paths misses the cache too. An edit to any file or
#   profile key a sha_fixed verdict depends on therefore misses the cache. A verdict is cached only when
#   merge-verdict produced it, the clone held the merge commit, and it is not unscorable/pr_state_unreadable.
#
# SEAMS: LOOMWRIGHT_REPLAY_EVAL_HELPERS (the automate-helpers.sh path, default beside this script),
#   LOOMWRIGHT_GH_BIN (the gh binary), LOOMWRIGHT_OUTCOME_LABEL_IGNORE (outcome-label.sh's ignore file).
#
# PORTABILITY: bash 3.2 + BSD/GNU userland; no mapfile, timeout, stat or sed -i; JSON only via jq --arg/--argjson.

set -u

RE_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$RE_HERE/outcome-label.sh"
RE_HELPERS="${LOOMWRIGHT_REPLAY_EVAL_HELPERS:-$RE_HERE/automate-helpers.sh}"
RE_GH="${LOOMWRIGHT_GH_BIN:-gh}"

RE_SINCE=""; RE_LIMIT=50; RE_DAYS=14; RE_NOW=""; RE_RECORD=1; RE_PROJECT_ARG=""; RE_USAGE=""
RE_PROJECT=""; RE_BASE=""; RE_LBASE=""; RE_REPO=""; RE_PV=""; RE_HHASH=""; RE_RHASH=""; RE_IHASH=""
RE_WORK=""; RE_REPLAYED=0; RE_HITS=0

_re_cleanup() { [ -n "$RE_WORK" ] && rm -rf "$RE_WORK" 2>/dev/null; return 0; }
trap '_re_cleanup' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# _re_git — git isolated from an inherited GIT_DIR / GIT_WORK_TREE and from hooks (a clone made from a
# template or a configured hooksPath must not run anything on checkout).
_re_git() {
  ( unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
    GIT_TERMINAL_PROMPT=0 exec git -c core.hooksPath=/dev/null -c advice.detachedHead=false "$@" )
}

# _re_static <status> <reason> — the result line when jq is missing: a constant shape, only closed tokens
# interpolated (keep its keys equal to the jq-built line's; test-replay-eval.sh checks both against the doc).
_re_static() {
  printf 'replay-eval: %s (%s)\n' "$1" "$2"
  printf 'REPLAY_EVAL_RESULT: {"schema_version":1,"status":"%s","reason":"%s","repo":null,"base":null,"window_days":null,"now":null,"since":null,"limit":null,"plugin_version":null,"helpers_hash":null,"risk_policy_hash":null,"ignore_hash":null,"selected":0,"replayed":0,"cache_hits":0,"matrix":{"tp":0,"fp":0,"fn":0,"tn":0},"precision":"n/a","recall":"n/a","coverage":{"scored":0,"unscorable":{"total":0,"reasons":{}},"pending":0,"unknown":{"total":0,"reasons":{}},"other_base":0,"sha_fixed":0,"not_replayable":0},"prs":[]}\n' "$1" "$2"
}

# _re_finish <status> <reason> [<rows file>] — print the report and the ONE result line, record on ok, exit 0.
_re_finish() {
  local st="$1" why="$2" rows="${3:-}" res now_iso
  if ! command -v jq >/dev/null 2>&1; then _re_static "$st" "$why"; exit 0; fi
  [ -n "$rows" ] && [ -f "$rows" ] || rows=/dev/null
  res="$(jq -cs --arg st "$st" --arg why "$why" --arg repo "$RE_REPO" --arg base "$RE_BASE" \
      --arg days "$RE_DAYS" --arg now "$RE_NOW" --arg since "$RE_SINCE" --arg limit "$RE_LIMIT" \
      --arg pv "$RE_PV" --arg hh "$RE_HHASH" --arg rh "$RE_RHASH" --arg ih "$RE_IHASH" \
      --argjson replayed "$RE_REPLAYED" --argjson hits "$RE_HITS" '
    def nul: if . == "" then null else . end;
    def num: if . == "" then null else tonumber end;
    def frac($n; $d): if $d == 0 then "n/a" else "\($n)/\($d)" end;
    def bad: .label.label == "reverted" or .label.label == "follow_up_fix";
    def bucket:
      if .other_base then "other_base"
      elif .verdict.replay_conclusion == "unscorable" then "unscorable"
      elif (.label.label == "reverted" or .label.label == "follow_up_fix" or .label.label == "stayed") | not then
        (if .label.label == "pending" then "pending" else "unknown" end)
      else "scored" end;
    def cell:
      if bucket != "scored" then null
      elif .verdict.replay_conclusion == "would_block" then (if bad then "tp" else "fp" end)
      else (if bad then "fn" else "tn" end) end;
    def tally(f): reduce (.[] | f) as $x ({}; .[$x] += 1);
    (if $st == "ok" then . else [] end) as $rows
    | [$rows[] | . as $r | {pr, coverage: bucket, cell: cell,
        label: (.label.label // null), label_reason: (.label.reason // null), by: (.label.by // null),
        evidence_sha: (.label.evidence_sha // null),
        replay_conclusion: (.verdict.replay_conclusion // null), replay_reason: (.verdict.replay_reason // null),
        verdict_source: (.verdict.source // null)}] as $prs
    | ($prs | map(.cell)) as $cells
    | {tp: ($cells | map(select(. == "tp")) | length), fp: ($cells | map(select(. == "fp")) | length),
       fn: ($cells | map(select(. == "fn")) | length), tn: ($cells | map(select(. == "tn")) | length)} as $m
    | {schema_version: 1, status: $st, reason: ($why | nul), repo: ($repo | nul), base: ($base | nul),
       window_days: ($days | num), now: (if $now == "" then null else ($now | tonumber | todate) end),
       since: ($since | nul), limit: ($limit | num), plugin_version: ($pv | nul),
       helpers_hash: ($hh | nul), risk_policy_hash: ($rh | nul), ignore_hash: ($ih | nul),
       selected: ($prs | length), replayed: $replayed, cache_hits: $hits,
       matrix: $m, precision: frac($m.tp; $m.tp + $m.fp), recall: frac($m.tp; $m.tp + $m.fn),
       coverage: {scored: ($prs | map(select(.coverage == "scored")) | length),
         unscorable: {total: ($prs | map(select(.coverage == "unscorable")) | length),
                      reasons: ($prs | tally(select(.coverage == "unscorable") | .replay_reason // "none"))},
         pending: ($prs | map(select(.coverage == "pending")) | length),
         unknown: {total: ($prs | map(select(.coverage == "unknown")) | length),
                   reasons: ($prs | tally(select(.coverage == "unknown") | .label_reason // "none"))},
         other_base: ($prs | map(select(.coverage == "other_base")) | length),
         sha_fixed: ([$rows[] | .verdict.sha_fixed // 0] | add // 0),
         not_replayable: ([$rows[] | .verdict.not_replayable // 0] | add // 0)},
       prs: $prs}' "$rows" 2>/dev/null)"
  if [ -z "$res" ]; then _re_static unverified result_unbuildable; exit 0; fi
  if [ "$st" = ok ]; then
    printf '%s\n' "$res" | jq -r '
      "replay-eval: \(.repo // "?") base \(.base // "?"), window \(.window_days) days, as of \(.now // "?") — ADVISORY, local only",
      (.prs[] | "  #\(.pr)  label=\(.label // "-")\(if .label_reason then "/" + .label_reason else "" end)  verdict=\(.replay_conclusion // "-")\(if .replay_reason then "/" + .replay_reason else "" end)  -> \(.cell // .coverage)\(if .verdict_source then " (" + .verdict_source + ")" else "" end)"),
      "Matrix: tp \(.matrix.tp)  fp \(.matrix.fp)  fn \(.matrix.fn)  tn \(.matrix.tn)   precision \(.precision)   recall \(.recall)",
      "Coverage: scored \(.coverage.scored), unscorable \(.coverage.unscorable.total) \(.coverage.unscorable.reasons | tojson), pending \(.coverage.pending), unknown \(.coverage.unknown.total) \(.coverage.unknown.reasons | tojson), other_base \(.coverage.other_base); conditions sha_fixed \(.coverage.sha_fixed) / not_replayable \(.coverage.not_replayable)",
      "Only sha_fixed conditions are scored: would_pass means today'"'"'s sha-fixed conditions pass. Replayed \(.replayed), cache hits \(.cache_hits)."' 2>/dev/null
  else
    printf 'replay-eval: %s (%s)\n' "$st" "$why"
  fi
  printf 'REPLAY_EVAL_RESULT: %s\n' "$res"
  if [ "$st" = ok ] && [ "$RE_RECORD" -eq 1 ] && [ -n "$RE_PROJECT" ]; then
    now_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
    {
      mkdir -p "$RE_PROJECT/.supervisor/eval" \
        && { [ ! -s "$RE_WORK/newcache.jsonl" ] \
             || jq -c --arg ra "$now_iso" '. + {recorded_at: $ra}' "$RE_WORK/newcache.jsonl" \
                  >>"$RE_PROJECT/.supervisor/eval/replay-prs.jsonl"; } \
        && printf '%s\n' "$res" | jq -c --arg ra "$now_iso" 'del(.prs) + {recorded_at: $ra}' \
             >>"$RE_PROJECT/.supervisor/eval/replay-results.jsonl"
    } 2>/dev/null || true
  fi
  exit 0
}

# _re_fail <status> <reason> <stderr detail> — ONE stderr line, then the zero-count result.
_re_fail() { printf 'replay-eval: %s\n' "$3" >&2; _re_finish "$1" "$2"; }

_re_usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$RE_HERE/replay-eval.sh"; }

# _re_blank_bad_args — blank every value the argv checks below would refuse, so a result built on an early exit
# reports it null (keep its rules equal to those checks).
_re_blank_bad_args() {
  case "$RE_LIMIT" in ''|*[!0-9]*) RE_LIMIT="" ;; *)
    if [ "${#RE_LIMIT}" -gt 4 ] || [ "$((10#$RE_LIMIT))" -lt 1 ] || [ "$((10#$RE_LIMIT))" -gt 1000 ]; then RE_LIMIT=""; fi ;; esac
  case "$RE_DAYS" in ''|*[!0-9]*) RE_DAYS="" ;; *)
    if [ "${#RE_DAYS}" -gt 5 ] || [ "$((10#$RE_DAYS))" -lt 1 ]; then RE_DAYS=""; fi ;; esac
  case "$RE_NOW" in ''|*[!0-9]*) RE_NOW="" ;; *) [ "${#RE_NOW}" -le 12 ] || RE_NOW="" ;; esac
  if [ -n "$RE_SINCE" ] && ! [[ $RE_SINCE =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then RE_SINCE=""; fi
  return 0
}

# ---- argv ------------------------------------------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --since|--limit|--window-days|--now|--project)
      if [ $# -lt 2 ]; then RE_USAGE="$1 needs a value"; shift; continue; fi
      case "$1" in
        --since) RE_SINCE="$2" ;; --limit) RE_LIMIT="$2" ;; --window-days) RE_DAYS="$2" ;;
        --now) RE_NOW="$2" ;; --project) RE_PROJECT_ARG="$2" ;;
      esac
      shift 2 ;;
    --no-record) RE_RECORD=0; shift ;;
    -h|--help) _re_usage; exit 0 ;;
    *) [ -n "$RE_USAGE" ] || RE_USAGE="unknown argument: $1"; shift ;;
  esac
done

# ---- 1. never in CI (before any gh call, clone or other check) ----------------------------------------------
if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
  # the refusal is built before argument validation: a value the checks below would refuse is reported null,
  # never fed raw into the result (a non-number into tonumber would turn refused_ci into result_unbuildable)
  _re_blank_bad_args
  _re_fail refused_ci ci "refused: CI / GITHUB_ACTIONS is set — a local read only, never a CI step"
fi

if [ -z "$RE_USAGE" ]; then
  case "$RE_LIMIT" in ''|*[!0-9]*) RE_USAGE="--limit must be a whole number 1..1000" ;; esac
  case "$RE_DAYS" in ''|*[!0-9]*) RE_USAGE="--window-days must be a positive whole number" ;; esac
  [ -n "$RE_NOW" ] || RE_NOW="$(date +%s)"
  case "$RE_NOW" in ''|*[!0-9]*) RE_USAGE="--now must be an epoch in whole seconds" ;; esac
  if [ -n "$RE_SINCE" ] && ! [[ $RE_SINCE =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
    RE_USAGE="--since must be a date YYYY-MM-DD"
  fi
fi
if [ -z "$RE_USAGE" ]; then
  if [ "${#RE_LIMIT}" -gt 4 ] || [ "$((10#$RE_LIMIT))" -lt 1 ] || [ "$((10#$RE_LIMIT))" -gt 1000 ]; then RE_USAGE="--limit must be a whole number 1..1000"; fi
  if [ "${#RE_DAYS}" -gt 5 ] || [ "$((10#$RE_DAYS))" -lt 1 ]; then RE_USAGE="--window-days must be a positive whole number"; fi
  [ "${#RE_NOW}" -le 12 ] || RE_USAGE="--now must be an epoch in whole seconds"
fi
if [ -n "$RE_USAGE" ]; then RE_LIMIT=""; RE_DAYS=""; RE_NOW=""; _re_blank_bad_args; _re_fail unverified usage "usage: $RE_USAGE"; fi
RE_LIMIT=$((10#$RE_LIMIT)); RE_DAYS=$((10#$RE_DAYS)); RE_NOW=$((10#$RE_NOW))

# ---- tools ------------------------------------------------------------------------------------------------
command -v jq >/dev/null 2>&1 || { echo "replay-eval: jq not found on PATH — no eval" >&2; _re_static unverified jq_missing; exit 0; }
command -v git >/dev/null 2>&1 || _re_fail unverified git_missing "git not found on PATH — no eval"

# ---- project, base, keys --------------------------------------------------------------------------------------
if [ -n "$RE_PROJECT_ARG" ]; then
  [ -d "$RE_PROJECT_ARG" ] || _re_fail unverified not_a_git_repository "--project is not a directory"
  RE_PROJECT="$(_re_git -C "$RE_PROJECT_ARG" rev-parse --show-toplevel 2>/dev/null)"
else
  RE_PROJECT="$(_re_git rev-parse --show-toplevel 2>/dev/null)"
fi
[ -n "$RE_PROJECT" ] && [ -d "$RE_PROJECT" ] || { RE_PROJECT=""; _re_fail unverified not_a_git_repository "not inside a git work tree — no eval"; }
RE_PROJECT="$(cd "$RE_PROJECT" && pwd -P)"
RE_BASE="$(bash "$RE_HERE/resolve-base-branch.sh" --repo "$RE_PROJECT" </dev/null 2>/dev/null)" || RE_BASE=""
[ -n "$RE_BASE" ] || _re_fail unverified base_branch_unresolved "resolve-base-branch.sh found no base branch"
if _re_git -C "$RE_PROJECT" rev-parse --verify -q "refs/remotes/origin/$RE_BASE^{commit}" >/dev/null 2>&1; then
  RE_LBASE="refs/remotes/origin/$RE_BASE"
elif _re_git -C "$RE_PROJECT" rev-parse --verify -q "refs/heads/$RE_BASE^{commit}" >/dev/null 2>&1; then
  RE_LBASE="refs/heads/$RE_BASE"
else
  _re_fail unverified base_ref_missing "neither origin/$RE_BASE nor $RE_BASE is a commit in the project"
fi
[ -f "$RE_HELPERS" ] || _re_fail unverified helpers_missing "merge-verdict helpers not found: $RE_HELPERS"

RE_PV="$(jq -r '.version // empty | strings' "$RE_HERE/../.claude-plugin/plugin.json" 2>/dev/null)" || RE_PV=""
ol_load_ignore
RE_IHASH="$(ol_ignore_hash)"

# _re_helpers_hash — the cache key's helpers_hash (header: CACHE KEY); prints "" when a file cannot be read.
_re_helpers_hash() {
  local d f b list
  d="$(cd "$(dirname "$RE_HELPERS")" 2>/dev/null && pwd -P)" || return 0
  list="$(
    { printf '%s\n' "$d/$(basename "$RE_HELPERS")"
      for f in "$d"/automate-helpers.d/*.sh "$d"/*.sh; do
        [ -f "$f" ] || continue
        b="${f##*/}"
        case "$b" in test-*.sh|outcome-label.sh|replay-eval.sh) continue ;; esac
        printf '%s\n' "$f"
      done; } | env LC_ALL=C sort -u)"
  while IFS= read -r f; do
    [ -z "$f" ] || [ -r "$f" ] || return 0
  done <<EOF
$list
EOF
  while IFS= read -r f; do
    [ -z "$f" ] || cat -- "$f"
  done <<EOF | _re_git hash-object --stdin 2>/dev/null
$list
EOF
}
RE_HHASH="$(_re_helpers_hash)"

# _re_risk_policy_hash — the cache key's risk_policy_hash (header: CACHE KEY): `git hash-object` of everything the
# gate's own automation-profile.sh (beside the helpers: the one condition 6's risk classifier calls in its
# --owner-policy mode) prints for `get <project> risk_paths --value`, stdout and stderr together — the value, or the advisory that makes
# the classifier fall back to its built-in heuristic. Read through that helper only; "" when it cannot be hashed.
_re_risk_policy_hash() {
  local ap
  ap="$(cd "$(dirname "$RE_HELPERS")" 2>/dev/null && pwd -P)/automation-profile.sh" || return 0
  if [ -r "$ap" ]; then
    { bash "$ap" get "$RE_PROJECT" risk_paths --value 2>&1 </dev/null; printf '\n'; } | _re_git hash-object --stdin 2>/dev/null
  else
    printf 'automation-profile.sh absent\n' | _re_git hash-object --stdin 2>/dev/null
  fi
}
RE_RHASH="$(_re_risk_policy_hash)"

RE_WORK="$(mktemp -d "${TMPDIR:-/tmp}/replay-eval.XXXXXX" 2>/dev/null)" || RE_WORK=""
case "${RE_WORK:-}/" in "$RE_PROJECT/"*) rm -rf "$RE_WORK"; RE_WORK="$(mktemp -d /tmp/replay-eval.XXXXXX 2>/dev/null)" || RE_WORK="" ;; esac
[ -n "$RE_WORK" ] || _re_fail unverified tmp_unavailable "could not create a temp dir"
: >"$RE_WORK/rows.jsonl"; : >"$RE_WORK/newcache.jsonl"

# ---- 3. select ------------------------------------------------------------------------------------------------
if [ -n "$RE_SINCE" ]; then
  ( cd "$RE_PROJECT" && "$RE_GH" pr list --state merged --limit "$RE_LIMIT" \
      --json number,url,mergeCommit,mergedAt,baseRefName,headRefOid --search "merged:>=$RE_SINCE" ) \
    >"$RE_WORK/list.json" 2>/dev/null </dev/null || _re_fail unverified gh_failed "gh pr list failed — no PRs read"
else
  ( cd "$RE_PROJECT" && "$RE_GH" pr list --state merged --limit "$RE_LIMIT" \
      --json number,url,mergeCommit,mergedAt,baseRefName,headRefOid ) \
    >"$RE_WORK/list.json" 2>/dev/null </dev/null || _re_fail unverified gh_failed "gh pr list failed — no PRs read"
fi
jq -e 'type == "array" and all(.[]; type == "object" and (.number | type) == "number" and .number >= 1
        and (.url | type) == "string" and (.url | test("^https://[^/]+/[^/]+/[^/]+/pull/[0-9]+$"))
        and (.baseRefName | type) == "string"
        and ((.headRefOid // "") | type) == "string" and ((.headRefOid // "") | test("^([0-9a-f]{40}|[0-9a-f]{64})?$"))
        and (.mergeCommit == null or ((.mergeCommit.oid // "") | type == "string" and test("^([0-9a-f]{40}|[0-9a-f]{64})?$"))))' \
  "$RE_WORK/list.json" >/dev/null 2>&1 || _re_fail unverified gh_output_unreadable "gh pr list output is not the expected PR list"
RE_REPO="$(jq -r '(.[0].url // "") | if . == "" then "" else (split("/") | "\(.[3])/\(.[4])") end' "$RE_WORK/list.json" 2>/dev/null)" || RE_REPO=""

# ---- per PR ---------------------------------------------------------------------------------------------------
# _re_cache_get <repo> <pr> <head> — the newest valid cache record for the key, or nothing
_re_cache_get() {
  local f="$RE_PROJECT/.supervisor/eval/replay-prs.jsonl"
  [ -s "$f" ] && [ -n "$RE_PV" ] && [ -n "$RE_HHASH" ] && [ -n "$RE_RHASH" ] || return 0
  jq -cR --arg repo "$1" --argjson pr "$2" --arg head "$3" --arg pv "$RE_PV" --arg hh "$RE_HHASH" --arg rh "$RE_RHASH" '
    fromjson? | objects
    | select(.repo == $repo and .pr == $pr and .head_sha == $head and .plugin_version == $pv and .helpers_hash == $hh
             and .risk_policy_hash == $rh)
    | select((.replay_conclusion == "would_pass" or .replay_conclusion == "would_block" or .replay_conclusion == "unscorable")
             and (.conditions | type) == "array")' "$f" 2>/dev/null | tail -n 1
}

# _re_clone <dir> <merge sha> <head sha> <pr> — build the replay clone; sets _RE_MERGE_OK. 1 = no head.
_re_clone() {
  local c="$1" m="$2" h="$3" n="$4" up pn
  _RE_MERGE_OK=0
  _re_git init -q "$c" >/dev/null 2>&1 || return 1
  _re_git -C "$c" remote add origin "file://$RE_PROJECT" >/dev/null 2>&1 || return 1
  if [ -n "$m" ] && _re_git -C "$c" fetch -q --no-tags origin "$m" >/dev/null 2>&1; then _RE_MERGE_OK=1; fi
  if ! _re_git -C "$c" cat-file -e "$h^{commit}" >/dev/null 2>&1; then
    if _re_git -C "$RE_PROJECT" cat-file -e "$h^{commit}" >/dev/null 2>&1; then
      _re_git -C "$c" fetch -q --no-tags origin "$h" >/dev/null 2>&1
    else
      up="$(_re_git -C "$RE_PROJECT" config --get remote.origin.url 2>/dev/null)"
      [ -n "$up" ] && _re_git -C "$c" fetch -q --no-tags "$up" "refs/pull/$n/head" >/dev/null 2>&1
    fi
  fi
  _re_git -C "$c" cat-file -e "$h^{commit}" >/dev/null 2>&1 || return 1
  _re_git -C "$c" checkout -q --detach "$h" >/dev/null 2>&1 || return 1
  # the clone names the project's repo the way the project does (the automation profile, and with it condition 6's
  # owner risk_paths, is keyed by the origin slug), but can reach no remote: protocol.allow=never plus every named
  # protocol.<name>.allow=never (git consults the per-protocol key before protocol.allow, so a global
  # protocol.https.allow=always would otherwise win) refuse every transport (fetch, ls-remote, set-head -a, push)
  # before it connects. Set only now, after the clone's own fetches. No project origin ⇒ the clone has none.
  up="$(_re_git -C "$RE_PROJECT" config --get remote.origin.url 2>/dev/null)"
  _re_git -C "$c" config protocol.allow never >/dev/null 2>&1 || return 1
  for pn in file git ssh http https ftp ftps ext; do
    _re_git -C "$c" config "protocol.$pn.allow" never >/dev/null 2>&1 || return 1
  done
  if [ -n "$up" ]; then
    _re_git -C "$c" remote set-url origin "$up" >/dev/null 2>&1 || return 1
  else
    _re_git -C "$c" remote remove origin >/dev/null 2>&1
  fi
  # the clone names its base the way the project does today (condition 2 reads origin/HEAD locally, no set-head)
  if [ "$_RE_MERGE_OK" = 1 ]; then
    _re_git -C "$c" update-ref "refs/remotes/origin/$RE_BASE" "$m" >/dev/null 2>&1 \
      && _re_git -C "$c" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$RE_BASE" >/dev/null 2>&1
  fi
  return 0
}

# _re_own_unscorable <reason> — the eval's own unscorable verdict (never cached)
_re_own_unscorable() {
  jq -cn --arg r "$1" '{source: "none", replay_conclusion: "unscorable", replay_reason: $r, sha_fixed: 0, not_replayable: 0}'
}

# _re_replay <url> <pr> <merge> <head> <repo> — print the verdict object; queue a cache record when cacheable
_re_replay() {
  local url="$1" n="$2" m="$3" h="$4" repo="$5" c out rc=0 v
  c="$(mktemp -d "$RE_WORK/clone.XXXXXX" 2>/dev/null)" || { _re_own_unscorable head_unavailable; return 0; }
  if ! _re_clone "$c" "$m" "$h" "$n"; then
    rm -rf "$c" 2>/dev/null; _re_own_unscorable head_unavailable; return 0
  fi
  out="$(cd "$c" && env -u GIT_ALLOW_PROTOCOL -u GIT_CONFIG_PARAMETERS -u GIT_CONFIG_COUNT bash "$RE_HELPERS" merge-verdict "$url" --replay --root "$c" </dev/null 2>/dev/null)" || rc=$?
  rm -rf "$c" 2>/dev/null
  if [ "$rc" -ne 0 ] || ! printf '%s' "$out" | jq -se 'length == 1 and (.[0] | type == "object"
        and (.replay_conclusion == "would_pass" or .replay_conclusion == "would_block" or .replay_conclusion == "unscorable")
        and (.conditions | type) == "array")' >/dev/null 2>&1; then
    _re_own_unscorable verdict_unreadable; return 0
  fi
  v="$(printf '%s' "$out" | jq -c '{replay_conclusion,
        replay_reason: (if .replay_conclusion == "unscorable" and (.replay_reason | type) == "string" then .replay_reason else null end),
        merge_commit_sha: (if (.merge_commit_sha | type) == "string" then .merge_commit_sha else null end),
        conditions: [.conditions[] | objects | {id: (.id // null), replay_class: (.replay_class // null), status: (.status // null)}]}
      | .sha_fixed = ([.conditions[] | select(.replay_class == "sha_fixed")] | length)
      | .not_replayable = ([.conditions[] | select(.status == "not_replayable")] | length)' 2>/dev/null)"
  [ -n "$v" ] || { _re_own_unscorable verdict_unreadable; return 0; }
  if [ "$_RE_MERGE_OK" = 1 ] && [ -n "$RE_PV" ] && [ -n "$RE_HHASH" ] && [ -n "$RE_RHASH" ] \
     && ! printf '%s' "$v" | jq -e '.replay_reason == "pr_state_unreadable"' >/dev/null 2>&1; then
    printf '%s' "$v" | jq -c --arg repo "$repo" --argjson pr "$n" --arg head "$h" --arg pv "$RE_PV" --arg hh "$RE_HHASH" \
        --arg rh "$RE_RHASH" \
      '{schema_version: 1, repo: $repo, pr: $pr, head_sha: $head, plugin_version: $pv, helpers_hash: $hh,
        risk_policy_hash: $rh} + .' \
      >>"$RE_WORK/newcache.jsonl" 2>/dev/null
  fi
  printf '%s' "$v" | jq -c '. + {source: "replay"}'
}

# one \037-separated record per PR (a non-whitespace IFS, so an empty field never collapses), newest merge first;
# a base name holding a control character is unreadable output, never split wrongly
jq -r 'sort_by(.mergedAt // "", .number) | reverse | .[]
       | if (.baseRefName | test("[\u0000-\u001f]")) then error("base") else . end
       | [(.number | tostring), .url, (.mergeCommit.oid // ""), .baseRefName, (.headRefOid // "")]
       | join("\u001f")' "$RE_WORK/list.json" >"$RE_WORK/list.tsv" 2>/dev/null || _re_fail unverified gh_output_unreadable "gh pr list output is not the expected PR list"

while IFS=$'\037' read -r num url moid base head <&3; do
  [ -n "$num" ] || continue
  repo="$(printf '%s' "$url" | awk -F/ '{ print $4 "/" $5 }')"
  if [ "$base" != "$RE_BASE" ]; then
    jq -cn --argjson pr "$num" --arg url "$url" --arg base "$base" \
      '{pr: $pr, url: $url, base: $base, other_base: true, label: null, verdict: null}' >>"$RE_WORK/rows.jsonl"
    continue
  fi
  lab="$(ol_label_pr "$RE_PROJECT" "$RE_LBASE" "$RE_DAYS" "$RE_NOW" "$num" "$moid" 2>/dev/null)"
  [ -n "$lab" ] || lab='{"label":"unknown","reason":"git_unavailable"}'   # ol_label_pr prints nothing only without jq
  verdict=""
  if [ -z "$head" ]; then
    verdict="$(_re_own_unscorable head_unavailable)"
  else
    hit=""
    hit="$(_re_cache_get "$repo" "$num" "$head")"
    if [ -n "$hit" ]; then
      RE_HITS=$((RE_HITS + 1))
      verdict="$(printf '%s' "$hit" | jq -c '{replay_conclusion, replay_reason, sha_fixed: (.sha_fixed // 0), not_replayable: (.not_replayable // 0), source: "cache"}')"
    else
      verdict="$(_re_replay "$url" "$num" "$moid" "$head" "$repo")"
      [ "$(printf '%s' "$verdict" | jq -r '.source // ""' 2>/dev/null)" = replay ] && RE_REPLAYED=$((RE_REPLAYED + 1))
    fi
  fi
  [ -n "$verdict" ] || verdict="$(_re_own_unscorable verdict_unreadable)"
  jq -cn --argjson pr "$num" --arg url "$url" --arg base "$base" --argjson label "$lab" --argjson verdict "$verdict" \
    '{pr: $pr, url: $url, base: $base, other_base: false, label: $label, verdict: $verdict}' >>"$RE_WORK/rows.jsonl"
done 3<"$RE_WORK/list.tsv"

_re_finish ok "" "$RE_WORK/rows.jsonl"
