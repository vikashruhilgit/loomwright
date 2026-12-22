# automate-helpers.d/merge-verdict.sh — LIBRARY family (no subcommand, no usage line): the TRUSTED_MERGE_VERDICT
# assembler and the advisory /verify row reader behind automate-helpers.sh `merge-verdict`. Sourced by the
# dispatcher's `_ah_source merge-verdict` line; never run on its own.
#
# The conditions themselves are NOT here: merge_verdict() in automate-helpers.sh runs the gate's own condition
# functions through the shared runner `_ge_run verdict`, which hands each condition's id, status and reason to
# _mv_row_add below. This file only turns those rows into the one JSON object
# (docs/result-schemas/trusted-merge-verdict.md is the field authority). Everything is built with
# `jq --arg` / `--argjson`, never string-templated, so a reason carrying quotes, backticks or newlines stays data.
# It writes nothing and calls no `gh`, except _mv_replay_facts (merge-verdict --replay only): its one read, the
# merge-facts `gh pr view --json state,mergedAt,mergeCommit,headRefOid,baseRefName`, and one local `git rev-parse`.

# The reason a drain-backed condition carries when no --ctx was given (status not_run).
_MV_NOT_RUN_REASON="no_owned_drain (no --ctx given: this condition reads the owned drain's ctx)"

_mv_rows_init() { _MV_ROWS='[]'; }

# _mv_row_add <id> <status> <reason> — append one conditions[] entry; reason null on pass (or when empty).
_mv_row_add() {
  _MV_ROWS="$("$JQ" -c --arg id "$1" --arg st "$2" --arg r "$3" \
    '. + [{id: $id, status: $st, reason: (if $st == "pass" or $r == "" then null else $r end)}]' <<<"$_MV_ROWS")"
}

# _mv_row_replay <class or ""> <observed status or ""> <observed reason> — a replay's two extra keys on the LAST row
# _mv_row_add appended: replay_class (null for an id _GE_REPLAY_CLASS does not list) and observed_now (today's read of
# a live_state condition the replay ran, {status, reason}; null when it was not run).
_mv_row_replay() {
  _MV_ROWS="$("$JQ" -c --arg cls "$1" --arg st "$2" --arg r "$3" \
    '.[-1] += {replay_class: (if $cls == "" then null else $cls end),
               observed_now: (if $st == "" then null else {status: $st, reason: (if $st == "pass" or $r == "" then null else $r end)} end)}' \
    <<<"$_MV_ROWS")"
}

# _mv_replay_facts — the replay's merge facts, read before any condition: ONE `gh pr view <url> --json
# state,mergedAt,mergeCommit,headRefOid,baseRefName`, then the replay base `<mergeCommit.oid>^1` resolved in --root by
# `git rev-parse` under GIT_NO_LAZY_FETCH=1 (a partial clone never fetches the missing object; nothing is fetched —
# merge_verdict exports it for the whole replay, so every later git read the conditions make is under it too).
# Sets _MV_RPRE (pr_state_unreadable: the read failed or its shape is not trusted; pr_not_merged: state not MERGED or
# no merge commit; "" otherwise), _MV_RMERGED_AT, _MV_RMERGE_SHA and _MV_RBASE ("" when the first parent is not in
# --root's object store: condition 6 is then unreadable replay_base_unavailable).
_mv_replay_facts() {
  local mf mf_rc=0 st oid
  _MV_RPRE=""; _MV_RMERGED_AT=""; _MV_RMERGE_SHA=""; _MV_RBASE=""
  mf="$("$GH" pr view "$url" --json state,mergedAt,mergeCommit,headRefOid,baseRefName 2>/dev/null)" || mf_rc=$?
  if [ "$mf_rc" -ne 0 ] || ! printf '%s' "$mf" | "$JQ" -e 'type == "object" and (.state | type) == "string"
       and has("mergeCommit") and (.mergeCommit == null or ((.mergeCommit | type) == "object" and (.mergeCommit.oid | type) == "string"))' >/dev/null 2>&1; then
    _MV_RPRE=pr_state_unreadable; return 0
  fi
  st="$(printf '%s' "$mf" | "$JQ" -r '.state')"
  oid="$(printf '%s' "$mf" | "$JQ" -r '.mergeCommit.oid // "" | strings')"
  if [ "$st" != MERGED ] || [ -z "$oid" ]; then _MV_RPRE=pr_not_merged; return 0; fi
  # a full object name only (40 hex, or 64 under sha256): an abbreviated one could resolve to another commit in --root
  case "$oid" in *[!0-9a-f]*) _MV_RPRE=pr_state_unreadable; return 0 ;; esac
  [ "${#oid}" -eq 40 ] || [ "${#oid}" -eq 64 ] || { _MV_RPRE=pr_state_unreadable; return 0; }
  _MV_RMERGE_SHA="$oid"
  _MV_RMERGED_AT="$(printf '%s' "$mf" | "$JQ" -r '.mergedAt // "" | strings')"
  _MV_RBASE="$(GIT_NO_LAZY_FETCH=1 GIT_OPTIONAL_LOCKS=0 git -C "$root" rev-parse --verify -q "$oid^1^{commit}" 2>/dev/null)" || _MV_RBASE=""
  return 0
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
    if [ -n "${live_head:-}" ] && [ "$hs" = "$live_head" ]; then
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

# _mv_emit_replay — print the ONE replay object: _mv_emit's keys plus mode "replay" and the replay fields
# (docs/result-schemas/trusted-merge-verdict.md, the replay blocks). replay_conclusion reads ONLY the sha_fixed rows'
# own status, never observed_now: would_block when one is fail; else unscorable when the merge facts stopped the replay
# (replay_reason pr_state_unreadable / pr_not_merged), an id has no class, no sha_fixed condition ran, or one was not
# judged (unreadable / not_run); else would_pass. would_merge is always false; park_reason is the reason of the first
# sha_fixed fail in gate order (gate-eval's `PARK: ` text), else null.
_mv_emit_replay() {
  local ts
  _mv_verify_row ""
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  # live_head / live_base are declared but unset when the merge facts stopped the replay before _ge_run (set -u)
  "$JQ" -n \
    --arg pr_url "$url" --arg head "${live_head:-}" --arg base "${live_base:-}" --arg ts "$ts" \
    --argjson conditions "$_MV_ROWS" --arg flags "${RSB_FLAGS:-}" \
    --arg vstatus "$_MV_VSTATUS" --arg vdir "$_MV_VDIR" --arg vrow "$_MV_VROW" \
    --arg pre "$_MV_RPRE" --arg merged_at "$_MV_RMERGED_AT" --arg msha "$_MV_RMERGE_SHA" --arg rbase "$_MV_RBASE" '
    def nonempty: if . == "" then null else . end;
    ($conditions | map(select(.replay_class == "sha_fixed"))) as $fx
    | (if $pre != "" then ["unscorable", $pre]
       elif any($fx[]; .status == "fail") then ["would_block", null]
       elif any($conditions[]; .replay_class == null) then ["unscorable", "replay_class_missing"]
       elif ($fx | length) == 0 then ["unscorable", "no_sha_fixed_condition"]
       elif any($fx[]; .status != "pass" and .status != "not_applicable") then ["unscorable", "sha_fixed_not_judged"]
       else ["would_pass", null] end) as $c
    | {
        schema_version: 1,
        mode: "replay",
        pr_url: $pr_url,
        head_sha: ($head | nonempty),
        base: ($base | nonempty),
        ts: $ts,
        merged_at: ($merged_at | nonempty),
        merge_commit_sha: ($msha | nonempty),
        replay_base: ($rbase | nonempty),
        replay_conclusion: $c[0],
        replay_reason: $c[1],
        would_merge: false,
        park_reason: ([$fx[] | select(.status == "fail")] | first | .reason),
        conditions: $conditions,
        flags: ($flags | split("\n") | map(select(length > 0))),
        verify: {status: $vstatus, run_dir: ($vdir | nonempty), counts_row: ($vrow | nonempty)}
      }'
}
