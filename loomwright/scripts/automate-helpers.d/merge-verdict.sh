# automate-helpers.d/merge-verdict.sh — LIBRARY family (no subcommand, no usage line): the TRUSTED_MERGE_VERDICT
# assembler and the advisory /verify row reader behind automate-helpers.sh `merge-verdict`. Sourced by the
# dispatcher's `_ah_source merge-verdict` line; never run on its own.
#
# The conditions themselves are NOT here: merge_verdict() in automate-helpers.sh runs the gate's own condition
# functions through the shared runner `_ge_run verdict`, which hands each condition's id, status and reason to
# _mv_row_add below. This file only turns those rows into the one JSON object
# (docs/result-schemas/trusted-merge-verdict.md is the field authority). Everything is built with
# `jq --arg` / `--argjson`, never string-templated, so a reason carrying quotes, backticks or newlines stays data.
# It writes nothing and calls no `gh`.

# The reason a drain-backed condition carries when no --ctx was given (status not_run).
_MV_NOT_RUN_REASON="no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"

_mv_rows_init() { _MV_ROWS='[]'; }

# _mv_row_add <id> <status> <reason> — append one conditions[] entry; reason null on pass (or when empty).
_mv_row_add() {
  _MV_ROWS="$("$JQ" -c --arg id "$1" --arg st "$2" --arg r "$3" \
    '. + [{id: $id, status: $st, reason: (if $st == "pass" or $r == "" then null else $r end)}]' <<<"$_MV_ROWS")"
}

# _mv_run_head <run dir> — head_sha of the first `run_start` event in <run dir>/evidence.jsonl, or nothing.
_mv_run_head() {
  [ -f "$1/evidence.jsonl" ] || return 0
  { "$JQ" -r 'select(type == "object" and .event == "run_start") | .head_sha | strings' "$1/evidence.jsonl" 2>/dev/null || true; } \
    | head -n 1
  return 0
}

# _mv_verify_row <--verify-run dir or ""> — the advisory /verify row. Sets _MV_VSTATUS (current | stale | not_run),
# _MV_VDIR (the run dir read, or "") and _MV_VROW (the first `PASS: ` line of its summary.md, byte for byte, or "").
# Candidates: the --verify-run dir alone, else every <root>/.supervisor/verify/<run>/ newest first (mtime). The
# newest whose run_start head_sha is the judged live head is `current`; else the newest candidate is `stale`; no
# candidate is `not_run`. It never changes would_merge.
_mv_verify_row() {
  local _mv_vrun="$1" list="" d hs first=""
  _MV_VSTATUS=not_run; _MV_VDIR=""; _MV_VROW=""
  if [ -n "$_mv_vrun" ]; then
    [ -d "$_mv_vrun" ] && list="$_mv_vrun"
  else
    list="$(ls -1td -- "$root/.supervisor/verify"/*/ 2>/dev/null || true)"
  fi
  while IFS= read -r d; do
    [ -n "$d" ] && [ -d "$d" ] || continue
    [ "$d" = "/" ] || d="${d%/}"
    [ -n "$first" ] || first="$d"
    hs="$(_mv_run_head "$d")"
    if [ -n "$live_head" ] && [ "$hs" = "$live_head" ]; then
      _MV_VSTATUS=current; _MV_VDIR="$d"; break
    fi
  done <<MVLIST
$list
MVLIST
  if [ "$_MV_VSTATUS" = not_run ] && [ -n "$first" ]; then _MV_VSTATUS=stale; _MV_VDIR="$first"; fi
  if [ -n "$_MV_VDIR" ] && [ -f "$_MV_VDIR/summary.md" ]; then
    _MV_VROW="$(grep -m 1 '^PASS: ' "$_MV_VDIR/summary.md" 2>/dev/null || true)"
  fi
  return 0
}

# Caller scope: _mv_emit and _mv_verify_row run inside merge_verdict, after `_ge_run verdict`, and read its state
# through bash dynamic scope, never as arguments — merge_verdict's locals url and root, and from _GE_STATE_VARS
# live_head, live_base and RSB_FLAGS (condition 4's bypass flags). MV17 checks each name below is declared by
# merge_verdict and read here.
# mv-caller-scope: url root live_head live_base RSB_FLAGS
#
# _mv_emit <--verify-run dir or ""> — print the ONE TRUSTED_MERGE_VERDICT object (schema_version 1).
# would_merge: every condition pass or not_applicable. park_reason: the first fail / unreadable reason in gate
# order (the text gate-eval prints after `PARK: `), else the first not_run reason, else null.
_mv_emit() {
  local ts
  _mv_verify_row "$1"
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  "$JQ" -n \
    --arg pr_url "$url" --arg head "$live_head" --arg base "$live_base" --arg ts "$ts" \
    --argjson conditions "$_MV_ROWS" --arg flags "${RSB_FLAGS:-}" \
    --arg vstatus "$_MV_VSTATUS" --arg vdir "$_MV_VDIR" --arg vrow "$_MV_VROW" '
    def nonempty: if . == "" then null else . end;
    ($conditions | map(select(.status != "pass" and .status != "not_applicable"))) as $open
    | {
        schema_version: 1,
        pr_url: $pr_url,
        head_sha: ($head | nonempty),
        base: ($base | nonempty),
        ts: $ts,
        would_merge: (($open | length) == 0),
        park_reason: (([$open[] | select(.status == "fail" or .status == "unreadable")]
                       + [$open[] | select(.status == "not_run")]) | first | .reason),
        conditions: $conditions,
        flags: ($flags | split("\n") | map(select(length > 0))),
        verify: {status: $vstatus, run_dir: ($vdir | nonempty), counts_row: ($vrow | nonempty)}
      }'
}
