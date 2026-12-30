#!/usr/bin/env bash
# build-loop-evidence.sh — READ-ONLY loop-evidence builder: the unattended-quality funnel.
#
# ADVISORY / READ-ONLY / FAIL-SAFE — this script NEVER gates anything. It computes, per
# PR/run, the funnel  landed → clean → durable → cheap  from EXISTING .supervisor/ data
# plus a read-only `git log` of the repo containing the state dir. It writes NOTHING
# (except mktemp scratch), mutates NOTHING, and ALWAYS exits 0 — mirroring the
# read-postmortem.sh / read-rules.sh advisory-reader convention in this directory.
# Absent or malformed inputs degrade to labeled `insufficient_data` cells; numbers are
# NEVER invented (proxy token counts are always labeled as proxy).
#
# WHAT A RUN IS: one item worked on in one /automate run file ($STATE_DIR/automate/<run id>.md), once
# that file says it is finished, or one session_end event of a session outside /automate. The endings
# come from the run files, read by run_endings.py beside this script (its header holds the rules: what
# is finished, how a lane and its parent, a repeated PR and a log are kept to one run). The logs in
# $STATE_DIR/logs/*.jsonl add what only they know: token spend, repair rounds, the plugin version. A run
# without one has no data there, never 0. Without python3 only the logs are read, and Data quality says so.
#
# FUNNEL STAGES (per run). A stranded close-out is no run: it is the synthetic `reason: session_ended_without_completion` record close-stranded-run.sh
# writes when a session stops without its own session_end. That records a stopped session, not a
# run, so it is excluded from every denominator and counted under Data quality instead):
#   landed  — the PR's landing commit is found in git history (squash "(#N)" subject or
#             "Merge pull request #N" merge commit), or the run file says it merged: `yes(run_file)`.
#   clean   — no substantive human correction. FALSE-ZERO RULE (mandatory): a PR with
#             0 GitHub review rounds is still NOT clean when drain-internal signals fire:
#             fix_cycles>0 (review_heal_done events), heal_iterations>1, or >=3
#             consecutive <=6-line "drain cycle"-style commits on the PR branch (only
#             detectable for true merge commits — squash merges collapse the branch, in
#             which case that one signal is unavailable and noted under Data quality). 0 review rounds
#             with neither fix_cycles nor heal_iterations on record is not known, not clean.
#   durable — no revert / follow-up fix commit touching the same files within 14 days of
#             landing (from git history; "pending(<14d)" until the window closes).
#   cheap   — token spend: real ledger usage preferred; labeled transcript-byte proxy fallback.
#             Ledger sums are FILE-level: shown on every run of a multi-run file for display,
#             but attributed to exactly ONE run per file when summing era totals (no N-fold
#             inflation). A log file the extraction jq cannot process is LABELED under Data
#             quality ("log file <name> unparseable ...") — never silently dropped.
#
# ERA BUCKETS: runs grouped by per-run `plugin_version` (fallback: ship-date eras, labeled
# date_fallback) into pre/post advisory surfaces: rules seams (>=15.1.0, shipped
# ~2026-07-03) and orientation memos (>=15.12.0, shipped ~2026-07-20).
#
# RUBRIC: bucketed auto-authored vs human-approved ONLY when the data distinguishes them
# (rubric_source / rubric_human_approved fields); otherwise the whole column is labeled
# self_graded_unverified.
#
# FLAGS:
#   --state-dir <abs path>   root of all data reads (default ./.supervisor)
#   --jsonl                  machine-readable JSONL to stdout instead of markdown
#   --help                   usage
#
# PORTABILITY: macOS bash 3.2 + Linux CI. No associative arrays, no ${var,,}, no stat(1)
# at all (git commit epochs + `date +%s` only — sidesteps the BSD `stat -f` vs GNU
# `stat -c` flavor trap entirely), numeric-validated before any $(( )) under set -u, and
# NO ${var//...} pattern-substitution over corpus-sized strings (jq/awk stream instead —
# the bash-3.2 O(n^2) multibyte trap).
#
# Exit: ALWAYS 0. Diagnostics to stderr only; degradations listed in ## Data quality.

set -uo pipefail   # `set -e` intentionally omitted — an advisory read must NEVER fail its caller.

# ---------------------------------------------------------------------------- flags
STATE_DIR="./.supervisor"
JSONL=0

usage() {
  cat <<'EOF'
build-loop-evidence.sh — READ-ONLY unattended-quality funnel builder (advisory, never gates)

Usage: build-loop-evidence.sh [--state-dir <abs path>] [--jsonl] [--help]

  --state-dir <path>  Directory holding automate/, logs/, postmortem/, heal-signal/ (default ./.supervisor).
                      The repo containing this dir's PARENT is read via `git log` (read-only).
  --jsonl             Emit machine-readable JSONL lines instead of markdown.
  --help              This help.

Always exits 0. Absent/malformed inputs degrade to labeled insufficient_data cells.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --state-dir)
      if [ "$#" -ge 2 ] && [ -n "${2:-}" ]; then
        STATE_DIR="$2"; shift
      else
        echo "build-loop-evidence: --state-dir given without a value — keeping default ($STATE_DIR)" >&2
      fi
      ;;
    --jsonl) JSONL=1 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "build-loop-evidence: unknown flag '$1' ignored (fail-safe)" >&2 ;;
  esac
  shift
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---------------------------------------------------------------------------- scratch + helpers
WORK="$(mktemp -d 2>/dev/null || true)"
if [ -z "$WORK" ]; then
  # mktemp unavailable — fall back to a $$+$RANDOM path (not guessable-by-PID alone) and
  # refuse to reuse a pre-existing dir (no -p, no ||-swallow: a squattable path is worse
  # than no output). A status of 0 does not prove the create (uutils `mkdir` exits 0 on an existing
  # directory), so the directory must also be ours. If even that fails, emit a fully-labeled skeleton and exit 0.
  WORK="/tmp/loop-evidence.$$.$RANDOM"
  # mkdir-ok: a private scratch dir, nothing waits on it; the -O test below is what refuses a planted one
  if ! { mkdir "$WORK" 2>/dev/null && [ -O "$WORK" ] && [ ! -L "$WORK" ]; }; then
    if [ "$JSONL" -eq 1 ]; then
      printf '%s\n' '{"type":"data_quality","notes":["scratch dir unavailable (mktemp and fallback both failed) — builder cannot run, every cell insufficient_data"]}'
    else
      printf '%s\n' "# Loop evidence — unattended-quality funnel (advisory, read-only)"
      printf '%s\n' ""
      printf '%s\n' "## Per-run funnel"
      printf '%s\n' "insufficient_data — scratch dir unavailable, builder cannot run"
      printf '%s\n' ""
      printf '%s\n' "## Data quality"
      printf '%s\n' "- scratch dir unavailable (mktemp and fallback both failed) — builder cannot run, every cell insufficient_data"
    fi
    exit 0
  fi
fi
trap 'rm -rf "$WORK" 2>/dev/null' EXIT

DQ="$WORK/data-quality.txt"; : > "$DQ"
dq() { printf '%s\n' "$1" >> "$DQ" 2>/dev/null || true; }
# de-duplicated dq (for notes that would otherwise repeat per run). No process per call: it runs for every run.
# A note is one line, so a line break is the one separator no note holds.
NL=$'\n'; DQ_SEEN="$NL"
dq_once() { case "$DQ_SEEN" in *"$NL$1$NL"*) return 0 ;; esac; DQ_SEEN="$DQ_SEEN$1$NL"; dq "$1"; }

is_num() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

ROWS="$WORK/rows.tsv"; : > "$ROWS"          # final per-run rows for emission (23 cols)
RUNS_TSV="$WORK/runs.tsv"; : > "$RUNS_TSV"  # jq-joined raw run rows (pre-git)

# ---------------------------------------------------------------------------- preconditions
if ! command -v jq >/dev/null 2>&1; then
  # Without jq nothing is parseable — emit a fully-labeled skeleton and exit 0.
  if [ "$JSONL" -eq 1 ]; then
    printf '%s\n' '{"type":"data_quality","notes":["jq unavailable — all inputs unreadable, every cell insufficient_data"]}'
  else
    printf '%s\n' "# Loop evidence — unattended-quality funnel (advisory, read-only)"
    printf '%s\n' ""
    printf '%s\n' "## Per-run funnel"
    printf '%s\n' "insufficient_data — jq unavailable, inputs unreadable"
    printf '%s\n' ""
    printf '%s\n' "## Data quality"
    printf '%s\n' "- jq unavailable — all inputs unreadable, every cell insufficient_data"
  fi
  exit 0
fi

if [ ! -d "$STATE_DIR" ]; then
  dq "state dir not found at $STATE_DIR — every input absent, all cells insufficient_data"
fi

# Repo containing the state dir's parent (read-only git source). May legitimately not exist.
REPO_ROOT=""
if [ -d "$STATE_DIR" ]; then
  REPO_ROOT="$(cd "$STATE_DIR/.." 2>/dev/null && pwd || true)"
fi
GIT_OK=0
GITLOG="$WORK/gitlog.tsv"; : > "$GITLOG"
if [ -n "$REPO_ROOT" ] && command -v git >/dev/null 2>&1 \
   && git -C "$REPO_ROOT" rev-parse --show-toplevel >/dev/null 2>&1; then
  # One capture reused for all PRs: sha <TAB> commit-epoch <TAB> parents <TAB> subject
  if git -C "$REPO_ROOT" log --format='%H%x09%ct%x09%P%x09%s' >"$GITLOG" 2>/dev/null && [ -s "$GITLOG" ]; then
    GIT_OK=1
  fi
fi
[ "$GIT_OK" -eq 1 ] || dq "git history unavailable for state-dir parent — landed/durable/drain-cycle cells insufficient_data"

NOW_EPOCH="$(date -u +%s 2>/dev/null || true)"
is_num "$NOW_EPOCH" || NOW_EPOCH=0

# ---------------------------------------------------------------------------- phase 1: collect (jq only)
RUNS_RAW="$WORK/runs-raw.jsonl"; : > "$RUNS_RAW"
DRAIN_RAW="$WORK/drain-raw.jsonl"; : > "$DRAIN_RAW"
LOGS_SEEN=0
STRANDED=0
if [ -d "$STATE_DIR/logs" ]; then
  for f in "$STATE_DIR"/logs/*.jsonl; do
    [ -e "$f" ] || continue
    LOGS_SEEN=1
    base="$(basename "$f")"
    # session_end runs + per-file token-ledger sums (malformed lines skipped element-locally).
    # real_tokens guards EACH usage field BEFORE any arithmetic — a string-typed field
    # degrades to 0 instead of aborting the whole file's jq. Any residual jq abort (e.g. a
    # non-object "usage") is LABELED via the || dq branch below, never silently dropped.
    # ledger_*_attr fields carry the file-level sums on the file's LAST session_end ONLY
    # (0 on the rest) so era aggregation counts each file's tokens exactly once.
    jq -R 'fromjson? // empty' "$f" 2>/dev/null | jq -s -c --arg file "$base" '
      ([ .[] | select(type=="object")
             | select(((.event // .type // "") | tostring) | test("^session_end"))
             | select((.reason // "") != "session_ended_without_completion") ]) as $ends
      | ([ .[] | select(type=="object") | select((.event // "") == "token_ledger") ]) as $led
      | ($led | map(select(.proxy == true) | (.token_proxy_transcript_bytes // 0)
                    | if type=="number" then . else 0 end) | add // 0) as $proxy_bytes
      | ($led | map(select(.proxy != true)
                    | ((.usage // {}) as $u
                       | ([ $u.input_tokens, $u.output_tokens,
                            $u.cache_read_input_tokens, $u.cache_creation_input_tokens ]
                          | map(if type=="number" then . else 0 end) | add)))
               | add // 0) as $real_tokens
      | ($ends | length) as $n
      | range(0; $n) as $i
      | $ends[$i]
      | . + { log_file: $file, ledger_proxy_bytes: $proxy_bytes,
              ledger_real_tokens: $real_tokens, runs_in_file: $n,
              ledger_proxy_bytes_attr: (if $i == ($n - 1) then $proxy_bytes else 0 end),
              ledger_real_tokens_attr: (if $i == ($n - 1) then $real_tokens else 0 end) }
    ' >> "$RUNS_RAW" 2>/dev/null \
      || dq "log file $base unparseable by the runs-extraction jq — its session_end runs omitted"
    _str="$(jq -R 'fromjson? // empty' "$f" 2>/dev/null | jq -s '[ .[] | select(type=="object")
             | select(((.event // .type // "") | tostring) | test("^session_end"))
             | select((.reason // "") == "session_ended_without_completion") ] | length' 2>/dev/null)"
    case "$_str" in ''|*[!0-9]*) _str=0 ;; esac
    STRANDED=$((STRANDED + _str))
    # drain-internal fix_cycles signals (review_heal_done events)
    jq -R 'fromjson? // empty' "$f" 2>/dev/null | jq -c '
      select(type=="object") | select((.event // "") == "review_heal_done")
      | { pr_url: ((.pr_url // "") | tostring),
          fix_cycles: ((.fix_cycles // 0) | if type=="number" then . else 0 end) }
    ' >> "$DRAIN_RAW" 2>/dev/null \
      || dq_once "log file $base: drain-signal extraction aborted — its fix_cycles signals omitted"
  done
fi
[ "$LOGS_SEEN" -eq 1 ] || dq "no session logs at $STATE_DIR/logs/*.jsonl — token spend is not recorded for any run"
[ "$STRANDED" -eq 0 ] || dq "$STRANDED stranded close-out record(s) (reason session_ended_without_completion, written by close-stranded-run.sh) excluded — a session that stopped without its own session_end, not a run; a log holding only one contributes no run and no token sum"

# Run endings from the run files, with the log records above joined to them. On any failure the log records stand.
ENDINGS="$WORK/endings.json"; : > "$ENDINGS"
if [ -d "$STATE_DIR/automate" ]; then
  JOINED="$WORK/joined.jsonl"
  if PYTHONDONTWRITEBYTECODE=1 python3 "$SCRIPT_DIR/run_endings.py" --state-dir "$STATE_DIR" --logs "$RUNS_RAW" \
       > "$JOINED" 2>/dev/null && [ -s "$JOINED" ]; then
    head -n 1 "$JOINED" > "$ENDINGS"
    tail -n +2 "$JOINED" > "$RUNS_RAW"
    jq -r '
      (if .unreadable_run_files > 0 then "\(.unreadable_run_files) run file(s) could not be read — their runs are not counted" else empty end),
      (if .unreadable_result_files > 0 then "\(.unreadable_result_files) result file(s) of a run could not be read — their figures are not recorded" else empty end),
      (if .counted_once > 0 then "\(.counted_once) finished run(s) repeat the PR or the item of another one — counted once" else empty end),
      (if .sessions_of_unfinished_runs > 0 then "\(.sessions_of_unfinished_runs) session log ending(s) belong to a run its run file does not call finished — not counted as runs" else empty end)
    ' "$ENDINGS" >> "$DQ" 2>/dev/null || true
  else
    dq "run files could not be read (python3 missing or failed) — only runs with a session log ending are counted"
  fi
fi

# Postmortem corpus (review rounds, root-cause classes). Curation records skipped.
PM="$STATE_DIR/postmortem/results.jsonl"
PM_JSON="$WORK/pm.jsonl"; : > "$PM_JSON"
if [ -s "$PM" ]; then
  jq -R 'fromjson? // empty' "$PM" 2>/dev/null | jq -c '
    select(type=="object")
    | select((.source // "") != "curation")
    | { key: (((.repo // "") | tostring | ascii_downcase) + "#" + ((.number // "") | tostring)),
        review_rounds: (.review_rounds // null),
        ts: ((.ts // "") | tostring),
        classes: ([ (.categories // [])[] | (.class // empty) ]) }
  ' >> "$PM_JSON" 2>/dev/null || true
  [ -s "$PM_JSON" ] || dq "postmortem/results.jsonl present but yielded no parseable data lines — review-round cells insufficient_data"
else
  dq "postmortem/results.jsonl absent or empty — review-round + root-cause-class cells insufficient_data"
fi

# Heal-signal confusion-matrix trend points.
HS="$STATE_DIR/heal-signal/results.jsonl"
HS_SUMMARY=""
if [ -s "$HS" ]; then
  HS_SUMMARY="$(jq -R 'fromjson? // empty' "$HS" 2>/dev/null | jq -s -r '
    map(select(type=="object")) | if length == 0 then empty else
      (.[0]) as $first | (.[-1]) as $last
      | (length | tostring) + " points; first " + (($first.recorded_at // "?") | tostring)
        + " (n=" + (($first.n // "?")|tostring) + ", recall=" + (($first.recall_pct // "?")|tostring)
        + "%, coverage=" + (($first.coverage_pct // "?")|tostring) + "%) -> last "
        + (($last.recorded_at // "?") | tostring)
        + " (n=" + (($last.n // "?")|tostring) + ", recall=" + (($last.recall_pct // "?")|tostring)
        + "%, fp=" + (($last.false_positive_pct // "?")|tostring)
        + "%, coverage=" + (($last.coverage_pct // "?")|tostring) + "%)"
    end' 2>/dev/null || true)"
fi
if [ -z "$HS_SUMMARY" ]; then
  HS_SUMMARY="insufficient_data (heal-signal/results.jsonl absent, empty, or unparseable)"
  dq "heal-signal/results.jsonl absent/unparseable — heal-signal trend insufficient_data"
fi

# ---------------------------------------------------------------------------- phase 2: dedupe + join (jq)
# Key of a log-only record: pr_url when present, else task_id/session_id/log_file. Latest ts wins. A
# record with a run_id is one run already (run_endings.py).
# The postmortem join is FLOOR-RAISING, not first-wins. The ledger can legitimately hold MORE THAN ONE
# data line for the same repo#number: a re-gather by /pr-postmortem, or an /automate `learning-emit`
# DEGRADED line (its one `gh pr view` fetch failed) followed by its corrective COMPLETE line. Both share
# the key, because `repo`/`number` come from pr_url. review_rounds is a documented FLOOR, so the entry is
# the max review_rounds (tie-break latest ts), as in measure-heal-signal.py. A null/absent count sorts
# lowest via `// -1`, so a real count always beats "unknown".
# RUNS_TSV cols (24): label pr_url pr_num version ts heal_iters rubric fix_cycles log_file proxy_bytes
#                     real_tokens rubric_bucket runs_in_file proxy_bytes_attr real_tokens_attr
#                     (once-per-file era attribution) review_rounds classes run_id item source ending
#                     ended_at landing_sha:epoch parents (the last two joined in phase 3)
RUBRIC_DISTINGUISHABLE=0
if [ -s "$RUNS_RAW" ]; then
  rd="$(jq -s '[ .[] | select(has("rubric_source") or has("rubric_human_approved")) ] | length' "$RUNS_RAW" 2>/dev/null || printf 0)"
  is_num "$rd" && [ "$rd" -gt 0 ] && RUBRIC_DISTINGUISHABLE=1
  jq -s -r --slurpfile drain "$DRAIN_RAW" --slurpfile pm "$PM_JSON" '
    ($drain // []) as $dr
    | ($pm | group_by(.key) | map({ key: .[0].key, value: max_by([ (.review_rounds // -1), (.ts // "") ]) })
       | from_entries) as $rounds
    | map(select(type=="object"))
    | map(. + { _key: (if .run_id then "run:" + .run_id + " " + (.item // "")
                       elif ((.pr_url // "") | tostring) != "" then ((.pr_url // "")|tostring)
                       else ("nopr:" + ((.task_id // .session_id // .log_file // "?") | tostring)) end) })
    | group_by(._key) | map(max_by((.ts // "") | tostring))
    | .[]
    | ((.pr_url // "") | tostring) as $purl
    # NOTE: capture()? yields EMPTY (not null) on a non-match, which would swallow the whole
    # record — `// null` restores a null $cap so no-PR runs still flow through.
    | ($purl | (capture("github\\.com/(?<owner>[^/]+)/(?<repo>[^/]+)/pull/(?<num>[0-9]+)")? // null)) as $cap
    | (if $cap then ($cap.num) else "-" end) as $prnum
    | (if $cap then (($cap.owner + "/" + $cap.repo) | ascii_downcase) else "" end) as $prrepo
    # A log without a review_heal_done event had no repair round; without a log that is not known.
    | (if ((.source // "log") | endswith("log")) then 0 else "-" end) as $unsaid
    | (([ $dr[] | select((.pr_url // "") == $purl and $purl != "") | .fix_cycles ]
        + [ .file_fix_cycles | numbers ] | max) // $unsaid) as $fc
    | (if $prnum == "-" then null else $rounds[$prrepo + "#" + $prnum] end) as $review
    | [ ((.task_id // .session_id // .log_file // "?") | tostring),
        (if $purl == "" then "-" else $purl end),
        $prnum,
        ((.plugin_version // "-") | tostring),
        ((.ts // "-") | tostring),
        ((.heal_iterations // "-") | tostring),
        ((.rubric_score // "-") | tostring),
        ($fc | tostring),
        ((.log_file // "-") | tostring),
        ((.ledger_proxy_bytes // 0) | tostring),
        ((.ledger_real_tokens // 0) | tostring),
        (if has("rubric_source") or has("rubric_human_approved")
         then (if ((.rubric_source // "") == "human") or (.rubric_human_approved == true)
               then "human_approved" else "auto_authored" end)
         else "-" end),
        ((.runs_in_file // 1) | tostring),
        ((.ledger_proxy_bytes_attr // .ledger_proxy_bytes // 0) | tostring),
        ((.ledger_real_tokens_attr // .ledger_real_tokens // 0) | tostring),
        (($review.review_rounds // "-") | tostring),
        (($review.classes // []) | if length == 0 then "-" else join(",") end),
        (.run_id // "-"), (.item // "-"), (.source // "log"), (.ending // "-"), (.ended_at // "-") ]
    | map(if . == "" then "-" else . end) | @tsv
  ' "$RUNS_RAW" > "$RUNS_TSV" 2>/dev/null \
    || { : > "$RUNS_TSV"; dq "the runs could not be put together — none is shown, which does not mean there are none"; }
fi

# ---------------------------------------------------------------------------- phase 3: git enrichment + row build
era_of() {
  # $1 = plugin_version ("-" if absent), $2 = ts. Sets ERA + VER_DISPLAY.
  ERA="unknown"; VER_DISPLAY="unknown"
  _ver="${1:-}"; _ts="${2:-}"
  if [ -n "$_ver" ] && [ "$_ver" != "-" ]; then
    _maj="${_ver%%.*}"; _rest="${_ver#*.}"; _min="${_rest%%.*}"
    if is_num "$_maj" && is_num "$_min"; then
      if [ "$_maj" -gt 15 ] || { [ "$_maj" -eq 15 ] && [ "$_min" -ge 12 ]; }; then ERA="post_orientation_memos"
      elif [ "$_maj" -eq 15 ] && [ "$_min" -ge 1 ]; then ERA="post_rules_seams"
      else ERA="pre_rules"
      fi
      VER_DISPLAY="$_ver"
      return 0
    fi
  fi
  # ship-date fallback (lexicographic on the YYYY-MM-DD prefix — portable, no date parsing)
  _d="${_ts%%T*}"
  case "$_d" in
    20[0-9][0-9]-[0-1][0-9]-[0-3][0-9])
      if [ "$_d" \> "2026-07-19" ]; then ERA="post_orientation_memos"
      elif [ "$_d" \> "2026-07-02" ]; then ERA="post_rules_seams"
      else ERA="pre_rules"
      fi
      VER_DISPLAY="date_fallback:$_d"
      dq_once "one or more runs lack plugin_version — bucketed by ship-date fallback (labeled date_fallback), less precise than a version stamp"
      ;;
    *) dq_once "one or more runs lack BOTH plugin_version and a parseable ts — era bucket unknown" ;;
  esac
  return 0
}

# Git facts of every run's PR, read in a few passes: a process per run and commit would take minutes over
# hundreds of runs.
#
# LANDING: per PR number, the newest commit whose subject has "(#N)" or "Merge pull request #N".
# CAVEAT (heuristic): newest reference wins, so a LATER revert/reference commit mentioning (#N) becomes
# the landing SHA for that PR. Appends "<sha>:<epoch>" and the parents to each run, "-" when not found.
LANDED_TSV="$WORK/runs-landed.tsv"
awk -F'\t' '
  function keep(n) { if (!(n in at)) { at[n] = $1 ":" $2; parents[n] = ($3 == "" ? "-" : $3) } }
  FILENAME == ARGV[1] {
    s = $4
    if (match(s, /Merge pull request #[0-9]+( |$)/)) { m = substr(s, RSTART + 20, RLENGTH - 20); sub(/ $/, "", m); keep(m) }
    while (match(s, /\(#[0-9]+\)/)) { keep(substr(s, RSTART + 2, RLENGTH - 3)); s = substr(s, RSTART + RLENGTH) }
    next
  }
  { print $0 "\t" ($3 in at ? at[$3] "\t" parents[$3] : "-\t-") }
' "$GITLOG" "$RUNS_TSV" > "$LANDED_TSV" 2>/dev/null || : > "$LANDED_TSV"

# DURABLE: "<landing sha>:<epoch>" <TAB> none | ok | <the follow-up commit that touched the same files>.
# Candidate follow-ups are revert/fix-style subjects landed inside the 14 days (bounded 50, newest first).
# CAVEAT (heuristic): the subject regex is a conventional-prefix heuristic — non-conventional follow-up
# subjects ("bug:", "correct ...", "repair ...") are missed entirely → possible false durable=yes. Matching
# behavior is deliberately FROZEN (the published SPIKE verdicts rest on it).
DURABLE_TSV="$WORK/durable.tsv"; : > "$DURABLE_TSV"
LAND_IDS="$WORK/landings.txt"
awk -F'\t' '$23 != "-" && $24 != "-" { print $23 }' "$LANDED_TSV" 2>/dev/null | sort -u > "$LAND_IDS"
if [ -s "$LAND_IDS" ]; then
  FIX_IDS="$WORK/fixes.txt"
  awk -F'\t' '($2 ~ /^[0-9]+$/) && ($4 ~ /^([Rr]evert|fix|Fix|hotfix)/) { print $1 "\t" $2 }' "$GITLOG" > "$FIX_IDS"
  # A landing against its first parent; a follow-up as diff-tree lists it (nothing for a merge commit).
  cut -d: -f1 "$LAND_IDS" | git -C "$REPO_ROOT" log --no-walk=unsorted --stdin -m --first-parent --name-only \
    --format='%x01%H' > "$WORK/landing-files.txt" 2>/dev/null
  : > "$WORK/fix-files.txt"   # with no ids at all, --stdin would read HEAD
  [ ! -s "$FIX_IDS" ] || cut -f1 "$FIX_IDS" | git -C "$REPO_ROOT" log --no-walk=unsorted --stdin --no-renames --name-only \
    --format='%x01%H' > "$WORK/fix-files.txt" 2>/dev/null
  awk '
    FILENAME == ARGV[1] { if (/^\001/) c = substr($0, 2); else if ($0 != "") land[c] = land[c] $0 "\n"; next }
    FILENAME == ARGV[2] { if (/^\001/) c = substr($0, 2); else if ($0 != "") touch[c] = touch[c] $0 "\n"; next }
    FILENAME == ARGV[3] { split($0, f, "\t"); fix[++nf] = f[1]; when[nf] = f[2] + 0; next }
    {
      split($0, l, ":"); out = "ok"; tries = 0
      if (land[l[1]] == "") { print $0 "\tnone"; next }
      split("", mine); n = split(land[l[1]], name, "\n")
      for (i = 1; i < n; i++) mine[name[i]] = 1
      for (k = 1; k <= nf && tries < 50 && out == "ok"; k++) {
        if (when[k] <= l[2] + 0 || when[k] > l[2] + 1209600) continue
        tries++
        n = split(touch[fix[k]], name, "\n")
        for (i = 1; i < n; i++) if (name[i] in mine) { out = fix[k]; break }
      }
      print $0 "\t" out
    }
  ' "$WORK/landing-files.txt" "$WORK/fix-files.txt" "$FIX_IDS" "$LAND_IDS" > "$DURABLE_TSV" 2>/dev/null || : > "$DURABLE_TSV"
fi
awk -F'\t' 'FILENAME == ARGV[1] { d[$1] = $2; next } { print $0 "\t" ($23 in d ? d[$23] : "none") }' \
  "$DURABLE_TSV" "$LANDED_TSV" > "$RUNS_TSV.git" 2>/dev/null || : > "$RUNS_TSV.git"
[ "$(wc -l < "$RUNS_TSV.git")" -eq "$(wc -l < "$RUNS_TSV")" ] || {   # never lose a run to a failed git join
  dq "git history could not be joined to the runs — landed/durable/drain-cycle cells insufficient_data"
  GIT_OK=0
  awk '{ print $0 "\t-\t-\tnone" }' "$RUNS_TSV" > "$RUNS_TSV.git"
}

drain_cycle_check() {
  # $1 = parents of the landing commit. Sets DC = yes|no|unavailable.
  DC="unavailable"
  case "${1:-}" in
    *" "*) : ;;   # true merge commit — PR-branch commits reachable via parent2
    *)
      dq_once "squash-merged PRs collapse branch history — drain-cycle commit signal unavailable there (clean relies on fix_cycles/heal_iterations for those)"
      return 0 ;;
  esac
  _p1="${1%% *}"; _p2="${1#* }"; _p2="${_p2%% *}"
  # 3 or more consecutive commits of at most 6 changed lines with a repair-style subject. Newest-first
  # order is fine — consecutiveness is preserved either direction.
  DC="$(git -C "$REPO_ROOT" log -n 200 --cc --numstat --format='%x01%s' "$_p1..$_p2" 2>/dev/null | awk '
    function done_one() {
      if (!seen) return
      if (lines <= 6 && subj ~ /(fix|review|round|nit|heal|drain|address|bot)/) { if (++run > most) most = run } else run = 0
    }
    /^\001/ { done_one(); seen = 1; lines = 0; subj = tolower(substr($0, 2)); next }
    ($1 ~ /^[0-9]+$/) && ($2 ~ /^[0-9]+$/) { lines += $1 + $2 }
    END { done_one(); print (!seen ? "unavailable" : most >= 3 ? "yes" : "no") }')"
  return 0
}

durable_of() {
  # $1 = landing "<sha>:<epoch>", $2 = its answer from the pass above. Sets DURABLE.
  case "$2" in
    none) DURABLE="insufficient_data" ;;
    ok)
      if [ "$NOW_EPOCH" -ne 0 ] && [ "$NOW_EPOCH" -lt "$(( ${1#*:} + 1209600 ))" ]; then DURABLE="pending(<14d)"; else DURABLE="yes"; fi ;;
    *)
      DURABLE="no (follow-up fix ${2:0:7} touched same files <14d)"
      dq_once "durable is a file-overlap heuristic and is SENSITIVE to hot shared files — one wide fix/revert commit touching e.g. CLAUDE.md can mark many PRs non-durable at once; read clustered durable=no rows as a prompt to inspect, not a verdict" ;;
  esac
}

NO_PR=0
while IFS=$'\t' read -r label purl prnum ver ts hi rubric fc logfile pbytes rtok rbucket ninfile pbattr rtattr rr classes run_id item source ending ended_at landing parents after; do
  [ -n "${label:-}" ] || continue
  era_of "$ver" "$ts"

  # git stages
  landed="insufficient_data"
  DC="unavailable"; DURABLE="insufficient_data"
  if [ "$landing" != "-" ]; then
    landed="yes"
    drain_cycle_check "$parents"
    durable_of "$landing" "$after"
  elif [ "$ending" = "merged" ]; then
    landed="yes(run_file)"
    dq_once "the run file says one or more PRs merged and no commit here names them — landed is yes(run_file), and durable is not known"
  elif [ "$prnum" = "-" ]; then
    landed="insufficient_data(no_pr_url)"
    DURABLE="-"
  elif [ "$run_id" != "-" ]; then
    # The file states no merge, and a missing "(#N)" is no proof against one (a rebase merge has none).
    landed="insufficient_data(no_merge_record)"
    DURABLE="-"
  elif [ "$GIT_OK" -eq 1 ]; then
    landed="no(not_in_history)"
    DURABLE="-"
  fi
  if [ "$prnum" = "-" ] && [ "$run_id" != "-" ]; then NO_PR=$((NO_PR + 1)); fi

  # clean (FALSE-ZERO RULE: drain-internal signals override a 0-GitHub-rounds reading)
  reasons=""; not_clean=0
  if is_num "$rr" && [ "$rr" -gt 0 ]; then not_clean=1; reasons="${reasons}review_rounds=$rr "; fi
  if is_num "$fc" && [ "$fc" -gt 0 ]; then not_clean=1; reasons="${reasons}fix_cycles=$fc "; fi
  if is_num "$hi" && [ "$hi" -gt 1 ]; then not_clean=1; reasons="${reasons}heal_iterations=$hi "; fi
  if [ "$DC" = "yes" ]; then not_clean=1; reasons="${reasons}drain_cycle_commits "; fi
  if [ "$not_clean" -eq 1 ]; then
    clean="no (${reasons% })"
  elif ! is_num "$rr"; then
    clean="insufficient_data(no_postmortem)"
  elif ! is_num "$fc" && ! is_num "$hi"; then
    clean="insufficient_data(fix_rounds_not_recorded)"   # the false-zero rule has nothing to go by
  else
    clean="yes"
  fi

  # cheap
  cheap="insufficient_data"
  if is_num "$rtok" && [ "$rtok" -gt 0 ]; then
    cheap="real:${rtok}t"
  elif is_num "$pbytes" && [ "$pbytes" -gt 0 ]; then
    cheap="proxy:${pbytes}B"
    dq_once "token spend for one or more runs is a transcript-byte PROXY (labeled proxy:), not real usage"
  fi
  if is_num "$ninfile" && [ "$ninfile" -gt 1 ]; then
    dq_once "a session log file holds multiple session_end runs — its token sum is file-level, shared across those runs for per-run display; era totals count each file's sum exactly ONCE (attributed to the file's latest run)"
  fi
  is_num "${pbattr:-}" || pbattr=0
  is_num "${rtattr:-}" || rtattr=0

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$ERA" "$label" "$VER_DISPLAY" "$landed" "$clean" "$DURABLE" "$cheap" \
    "$hi" "$rr" "$fc" "$classes" "$pbytes" "$rtok" "$rubric" "$rbucket" \
    "$pbattr" "$rtattr" "$run_id" "$item" "$source" "$ending" "$purl" "$ended_at" >> "$ROWS"
done < "$RUNS_TSV.git"
[ "$NO_PR" -eq 0 ] || dq "$NO_PR finished run(s) name no PR in their run file — whether they merged is not known unless the file says so"

# rows.tsv cols (23): era label ver landed clean durable cheap heal_iters review_rounds
#                     fix_cycles classes proxy_bytes real_tokens rubric rubric_bucket
#                     proxy_bytes_attr real_tokens_attr  (summed ONCE per file in era totals)
#                     run_id item source ending pr_url ended_at

# ---------------------------------------------------------------------------- phase 4: era aggregation (awk)
ERAS="$WORK/eras.tsv"
awk -F'\t' '
  { era = $1; n[era]++
    if ($4 ~ /^yes/) landed[era]++
    if ($5 == "yes") clean[era]++
    if ($6 == "yes") durable[era]++
    # what is not known is in no share
    if ($4 ~ /^(yes|no)/) landed_n[era]++
    if ($5 ~ /^(yes|no)/) clean_n[era]++
    if ($6 ~ /^(yes|no)/) durable_n[era]++
    if ($7 ~ /^(real|proxy):/) tok_n[era]++
    if ($8 ~ /^[0-9]+$/) { hi_sum[era] += $8; hi_n[era]++ }
    if ($9 ~ /^[0-9]+$/) { rr_sum[era] += $9; rr_n[era]++ }
    if ($10 ~ /^[0-9]+$/) { fc_sum[era] += $10; fc_n[era]++ }
    if ($11 != "-" && $11 != "") { m = split($11, cl, ","); for (i = 1; i <= m; i++) mix[era SUBSEP cl[i]]++ }
    # token sums use the _attr cols ($16/$17): file-level ledger sums attributed to ONE
    # run per file — summing the per-run display cols ($12/$13) would inflate N-run files N-fold
    if ($16 ~ /^[0-9]+$/) pb[era] += $16
    if ($17 ~ /^[0-9]+$/) rt[era] += $17
  }
  END {
    for (era in n) {
      cm = ""
      for (k in mix) {
        split(k, kk, SUBSEP)
        if (kk[1] == era) cm = cm kk[2] "(" mix[k] ") "
      }
      sub(/ $/, "", cm)
      if (cm == "") cm = "-"
      printf "%s\t%d\t%d\t%d\t%d\t%s\t%s\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n",
        era, n[era], landed[era], clean[era], durable[era],
        (hi_n[era] ? sprintf("%.1f", hi_sum[era] / hi_n[era]) : "-"),
        (rr_n[era] ? sprintf("%.1f", rr_sum[era] / rr_n[era]) : "-"),
        (fc_n[era] ? fc_sum[era] : "-"), cm,
        (rt[era] ? "real:" rt[era] "t" : (pb[era] ? "proxy:" pb[era] "B" : "insufficient_data")),
        landed_n[era], clean_n[era], durable_n[era], hi_n[era], rr_n[era], fc_n[era], tok_n[era]
    }
  }
' "$ROWS" 2>/dev/null | sort > "$ERAS" || : > "$ERAS"

RUBRIC_LABEL="self_graded_unverified"
[ "$RUBRIC_DISTINGUISHABLE" -eq 1 ] && RUBRIC_LABEL="bucketed (auto_authored vs human_approved)"

[ -s "$DQ" ] || dq "none — all inputs present and parseable"

# ---------------------------------------------------------------------------- emission
if [ "$JSONL" -eq 1 ]; then
  jq -R -c 'split("\t") | select(.[0] != "")
    | {type:"run", era:.[0], run:.[1], version:.[2], landed:.[3], clean:.[4], durable:.[5], cheap:.[6],
       heal_iterations:.[7], review_rounds:.[8], fix_cycles:.[9], classes:.[10], rubric_score:.[13],
       rubric_bucket:.[14], run_id:.[17], item:.[18], source:.[19], ending:.[20], pr:.[21], ended_at:.[22]}
  ' "$ROWS" 2>/dev/null || true
  jq -R -c 'split("\t") | select(.[0] != "")
    | {type:"era_bucket", era:.[0], runs:.[1], landed:.[2], clean:.[3], durable:.[4], avg_heal_iterations:.[5],
       avg_review_rounds:.[6], fix_cycles:.[7], class_mix:.[8], advisory_tokens:.[9], landed_known:.[10],
       clean_known:.[11], durable_known:.[12], avg_heal_iterations_runs:.[13], avg_review_rounds_runs:.[14],
       fix_cycles_runs:.[15], advisory_tokens_runs:.[16]}
  ' "$ERAS" 2>/dev/null || true
  cat "$ENDINGS"
  jq -c -n --arg hs "$HS_SUMMARY" --arg rubric "$RUBRIC_LABEL" \
    '{type:"meta", heal_signal_trend:$hs, rubric_column:$rubric}' 2>/dev/null || true
  jq -c -n --rawfile notes "$DQ" \
    '{type:"data_quality", notes: ($notes | split("\n") | map(select(. != "")))}' 2>/dev/null || true
  exit 0
fi

printf '%s\n' "# Loop evidence — unattended-quality funnel (advisory, read-only)"
printf '%s\n' ""
printf '%s\n' "Advisory evidence readout — never gates anything; subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)."
printf '%s\n' "State dir: $STATE_DIR"
printf '%s\n' ""
if [ -s "$ENDINGS" ]; then
  printf '%s\n' "## Run endings (what the run files say)"
  jq -r '"One run is \(.run_is).",
    "\(.finished) finished, \(.merged) of them merged by the file'"'"'s own words. Not finished: "
    + ([.not_finished | to_entries[] | "\(.value) \(.key)"] | join(", ")) + ". Never picked: "
    + ([.never_picked | to_entries[] | "\(.value) \(.key)"] | join(", ")) + "."' "$ENDINGS" 2>/dev/null
  printf '%s\n' ""
fi
printf '%s\n' "## Per-run funnel"
if [ -s "$ROWS" ]; then
  printf '%s\n' "| run | version | landed | clean | durable | cheap |"
  printf '%s\n' "|---|---|---|---|---|---|"
  while IFS=$'\t' read -r era label ver landed clean durable cheap hi rr fc classes pbytes rtok rubric rbucket _; do
    [ -n "${era:-}" ] || continue
    printf '| %s | %s | %s | %s | %s | %s |\n' "$label" "$ver" "$landed" "$clean" "$durable" "$cheap"
  done < "$ROWS"
else
  printf '%s\n' "insufficient_data — no finished runs in the run files under $STATE_DIR/automate/, and no session_end events under $STATE_DIR/logs/"
fi
printf '%s\n' ""
printf '%s\n' "## Era buckets (advisory surfaces: rules seams >=15.1.0, orientation memos >=15.12.0)"
printf '%s\n' "Each share is out of the runs where the answer is known, and each average says how many runs it is from."
if [ -s "$ERAS" ]; then
  printf '%s\n' "| era | runs | landed | clean | durable | avg heal iters | avg review rounds | fix_cycles | root-cause class mix | advisory tokens |"
  printf '%s\n' "|---|---|---|---|---|---|---|---|---|---|"
  while IFS=$'\t' read -r era n landed clean durable ahi arr fc mix tok kl kc kd nh nr nf nt; do
    [ -n "${era:-}" ] || continue
    landed="$landed/$kl"; clean="$clean/$kc"; durable="$durable/$kd"
    [ "$kl" != 0 ] || landed="no data"
    [ "$kc" != 0 ] || clean="no data"
    [ "$kd" != 0 ] || durable="no data"
    printf '| %s | %s | %s | %s | %s | %s (%s runs) | %s (%s runs) | %s (%s runs) | %s | %s (%s runs) |\n' \
      "$era" "$n" "$landed" "$clean" "$durable" "$ahi" "$nh" "$arr" "$nr" "$fc" "$nf" "$mix" "$tok" "$nt"
  done < "$ERAS"
else
  printf '%s\n' "insufficient_data — no runs to bucket"
fi
printf '%s\n' ""
printf '%s\n' "## Rubric scores"
printf '%s\n' "Rubric column label: $RUBRIC_LABEL"
if [ "$RUBRIC_DISTINGUISHABLE" -eq 0 ]; then
  printf '%s\n' "(auto-authored vs human-approved rubrics are NOT distinguishable in the recorded data — whole column labeled self_graded_unverified)"
fi
if [ -s "$ROWS" ]; then
  printf '%s\n' "| run | rubric_score | bucket |"
  printf '%s\n' "|---|---|---|"
  while IFS=$'\t' read -r era label ver landed clean durable cheap hi rr fc classes pbytes rtok rubric rbucket _; do
    [ -n "${era:-}" ] || continue
    b="${rbucket:--}"
    [ "$b" = "-" ] && b="$RUBRIC_LABEL"
    printf '| %s | %s | %s |\n' "$label" "${rubric:--}" "$b"
  done < "$ROWS"
else
  printf '%s\n' "insufficient_data — no runs"
fi
printf '%s\n' ""
printf '%s\n' "## Heal-signal trend"
printf '%s\n' "$HS_SUMMARY"
printf '%s\n' ""
printf '%s\n' "## Data quality"
while IFS= read -r note; do
  [ -n "$note" ] && printf -- '- %s\n' "$note"
done < "$DQ"

exit 0
