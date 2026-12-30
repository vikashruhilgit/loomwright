#!/usr/bin/env bash
# build-insights.sh — generate a local, Obsidian-friendly INSIGHTS dashboard from the
# .supervisor/logs/*.jsonl session logs (v14.7.0). Read-only on the logs; writes derived
# markdown to .supervisor/insights/ (gitignored). Deterministic (jq), so the numbers are
# computed, not guessed.
#
# WORK + SESSION-PERFORMANCE + QUALITY come from the logs the plugin already writes.
# COST ($ billing) is intentionally NOT computed here — dollar figures live in Claude Code's
# own transcripts; the dashboard prints a COST stub pointing to `npx ccusage@latest`.
# TOKEN ECONOMICS (advisory) separately aggregates additive `token_ledger` JSONL events
# (real usage when present; otherwise a transcript-byte proxy — never labelled as tokens).
# Its PER-ITEM COST subsection (automate-speed/03) is read-token-ledger.sh --per-item's
# table: real per-message transcript usage per /automate item and phase.
#
# Usage:  build-insights.sh
# Exit:   0 always — a reporting tool must never break its caller. Prints the output path.

set -uo pipefail

# Resolve this script's own directory BEFORE cd'ing to the git root ($0 may be relative) —
# used to invoke the sibling build-loop-evidence.sh (Loop evidence) and build-feature-scorecard.sh
# (Feature scorecard), and to print the heal-signal refresh path. Fail-safe: if resolution fails,
# SCRIPT_DIR is empty and those sections degrade to their notes (never failing the build).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)" || SCRIPT_DIR=""

GITROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$GITROOT" 2>/dev/null || true

command -v jq >/dev/null 2>&1 || { echo "build-insights: jq required — skipping" >&2; exit 0; }

LOGS_DIR=".supervisor/logs"
OUT=".supervisor/insights"
RUNS="$OUT/runs"
ts_now="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"

shopt -s nullglob
files=("$LOGS_DIR"/*.jsonl)
if [ ${#files[@]} -eq 0 ]; then
  echo "build-insights: no session logs in $LOGS_DIR — run /supervisor first, then /insights."
  exit 0
fi
mkdir -p "$RUNS" 2>/dev/null || { echo "build-insights: cannot create $RUNS" >&2; exit 0; }

# 1) Collect ONE session_end record per log file (session_id = filename; tolerant of missing fields).
records="$(mktemp)"; trap 'rm -f "$records" 2>/dev/null' EXIT
for f in "${files[@]}"; do
  sid="$(basename "$f" .jsonl)"
  # tail -1 (below): a log normally holds one session_end (its final line); take the LAST one
  # in case a session was appended/replayed, so the newest record for that session wins.
  # The System Twin hard-signal fields (contract_conformance_status, contract_violations,
  # benchmark_status, benchmark_metric, benchmark_value, benchmark_delta) are FLAT scalars on
  # the session_end event (see docs/RESULT_SCHEMAS.md §"session_end JSONL hard-signal fields").
  # Field names are a hard contract with ST3 (writer) — do NOT rename. Older logs lack them, so
  # each defaults to null and renders as "not reported this session".
  # -R + fromjson?: a malformed / non-object line anywhere in the log is skipped per line — a plain
  # `jq -c` aborts at it and drops the session_end after it (and the metrics it carries).
  # num: every field the Summary SUMS is coerced here, once — a number stays, a numeric string
  # becomes its number, anything else is null (excluded, "not recorded"). One non-numeric value
  # in one session once made `add` throw and blanked the WHOLE Summary table.
  # ks_tag: knowledge_sources_used tags are model-written, so one source arrived as project_memory
  # AND project-memory and split its count across two table rows. Read-time normalization is the
  # canonical form in docs/result-schemas/session-end-jsonl.md §"Knowledge-source tag vocabulary":
  # the base tag (before the first ':') trimmed, lower-cased, '-' → '_'; the ':<qualifier>' kept
  # verbatim (a twin:<path> path is case-sensitive). Applied here so old logs aggregate correctly
  # without being rewritten; a tag repeated within one run after normalizing counts once.
  jq -Rc --arg sid "$sid" '
    def num: if type == "number" then . elif type == "string" then (tonumber? // null) else null end;
    def ks_tag: tostring | sub("^\\s+"; "") | sub("\\s+$"; "")
      | (index(":")) as $i
      | if $i == null then (ascii_downcase | gsub("-"; "_"))
        else ((.[0:$i] | ascii_downcase | gsub("-"; "_")) + .[$i:]) end;
    def ks_tags: if type == "array"
      then map(select(. != null) | ks_tag | select(. != ""))
           | reduce .[] as $t ([]; if index([$t]) == null then . + [$t] else . end)
      else [] end;
    fromjson? | select(type=="object" and .event=="session_end")
    | {sid:$sid, ts:(.ts//""), status:(.status//"unknown"), reason:(.reason//""), branch:(.branch//""),
       pr_url:(.pr_url//""), heal_decision:(.heal_decision//""),
       heal_iterations:(.heal_iterations|num), rubric_score:(.rubric_score//null),
       subtasks_completed:(.subtasks_completed|num), files_changed:(.files_changed|num),
       plugin_version:(.plugin_version//"unknown"),
       contract_conformance_status:(.contract_conformance_status//null),
       contract_violations:(.contract_violations|num),
       benchmark_status:(.benchmark_status//null),
       benchmark_metric:(.benchmark_metric//null),
       benchmark_value:(.benchmark_value//null),
       benchmark_delta:(.benchmark_delta//null),
       knowledge_sources_used:((.knowledge_sources_used//[]) | ks_tags),
       heal_first_decision:(.heal_first_decision//null),
       heal_new_findings:(.heal_new_findings|num)}
  ' "$f" 2>/dev/null | tail -1 >> "$records"
done

run_count="$(grep -c . "$records" 2>/dev/null)"; run_count="${run_count:-0}"
if [ "$run_count" -eq 0 ]; then
  echo "build-insights: logs present but no session_end events yet — nothing to summarize."
  exit 0
fi

# 2) One note per run, with Dataview-compatible YAML frontmatter (renders as a dashboard row in Obsidian).
while IFS= read -r r; do
  [ -n "$r" ] || continue
  sid="$(printf '%s' "$r" | jq -r '.sid')"
  {
    echo "---"
    printf '%s\n' "$r" | jq -r '
      "session_id: \(.sid)",
      (if .ts!="" then "created: \(.ts|split("T")[0])" else empty end),
      "status: \(.status)",
      (if .reason!=""        then "reason: \(.reason)"                   else empty end),
      (if .branch!=""        then "branch: \(.branch)"                   else empty end),
      (if .pr_url!=""         then "pr_url: \(.pr_url)"                   else empty end),
      (if .heal_decision!=""  then "heal_decision: \(.heal_decision)"    else empty end),
      (if .heal_iterations!=null   then "heal_iterations: \(.heal_iterations)"       else empty end),
      (if .rubric_score!=null      then "rubric_score: \"\(.rubric_score)\""         else empty end),
      (if .subtasks_completed!=null then "subtasks_completed: \(.subtasks_completed)" else empty end),
      (if .files_changed!=null     then "files_changed: \(.files_changed)"           else empty end),
      "plugin_version: \(.plugin_version)",
      (if .contract_conformance_status!=null then "contract_conformance_status: \(.contract_conformance_status)" else empty end),
      (if .contract_violations!=null then "contract_violations: \(.contract_violations)" else empty end),
      (if .benchmark_status!=null  then "benchmark_status: \(.benchmark_status)"      else empty end),
      (if .benchmark_metric!=null  then "benchmark_metric: \(.benchmark_metric)"      else empty end),
      (if .benchmark_value!=null   then "benchmark_value: \(.benchmark_value)"        else empty end),
      (if .benchmark_delta!=null   then "benchmark_delta: \(.benchmark_delta)"        else empty end),
      (if (.knowledge_sources_used|length)>0 then "knowledge_sources_used: [\(.knowledge_sources_used|join(", "))]" else empty end)
    '
    echo 'total_cost: "not captured — see Cost note (npx ccusage@latest)"'
    echo 'total_tokens: "not captured — see Cost note"'
    echo "tags: [type/session-log]"
    echo "---"
    echo
    echo "# Session $sid"
    echo
    printf '%s\n' "$r" | jq -r '
      "- **Status:** \(.status)\(if .reason=="session_ended_without_completion" then " (stranded close-out — the session ended without writing its own session_end)" else "" end)",
      "- **Self-heal:** \(.heal_decision // "—") (\(.heal_iterations // "—") iterations)",
      "- **Rubric:** \(.rubric_score // "—")",
      "- **Subtasks completed:** \(.subtasks_completed // "—")",
      "- **Files changed:** \(.files_changed // "—")",
      (if .contract_conformance_status!=null
         then "- **Contract conformance:** \(.contract_conformance_status) (\(.contract_violations // 0) advisory violation(s))"
         else empty end),
      (if .benchmark_status!=null
         then "- **Benchmark:** \(.benchmark_status)\(if .benchmark_metric!=null then " — \(.benchmark_metric)" else "" end)\(if .benchmark_value!=null then "=\(.benchmark_value)" else "" end)\(if .benchmark_delta!=null then " (delta \(.benchmark_delta))" else "" end)"
         else empty end),
      (if (.knowledge_sources_used|length)>0 then "- **Knowledge sources:** \(.knowledge_sources_used|join(", "))" else empty end),
      (if .pr_url!="" then "- **PR:** \(.pr_url)" else empty end)
    '
  } > "$RUNS/$sid.md"
done < "$records"

# 3) Aggregate (computed, not guessed) + write the dashboard.
# A STRANDED close-out is the synthetic record close-stranded-run.sh writes when a session ends
# without its own session_end (status failed + reason session_ended_without_completion). It records
# that the session stopped, not that a run failed: most are interactive or driver sessions whose
# result was recorded under another id. Counting them as Failed once made all 36 "failed" sessions
# synthetic and the completion rate 48%. So they are their own bucket, shown but excluded from
# Failed, from the completion-rate denominator and from the per-version table.
agg="$(jq -s '
  def stranded: .status=="failed" and .reason=="session_ended_without_completion";
  {
  total:     length,
  stranded:  (map(select(stranded)) | length),
  completed: (map(select(.status=="completed")) | length),
  failed:    (map(select(.status=="failed" and (stranded|not))) | length),
  heal_pass: (map(select(.heal_decision=="PASS"))| length),
  healed:    (map(select(.heal_iterations != null)) | length),
  avg_heal:  ((map(select(.heal_iterations != null) | .heal_iterations) | add // 0)
              / ((map(select(.heal_iterations != null)) | length) | if . == 0 then 1 else . end)),
  subtasks:  (map(.subtasks_completed // 0) | add),
  files:     (map(.files_changed // 0) | add),
  # --- findings-per-item metric (iq02 IQ01; additive; absent => not counted) ---
  first_runs:  (map(select(.heal_first_decision != null)) | length),
  first_pass:  (map(select(.heal_first_decision == "PASS")) | length),
  find_runs:   (map(select(.heal_new_findings != null)) | length),
  find_total:  ((map(select(.heal_new_findings != null) | .heal_new_findings) | add) // 0),
  # --- System Twin hard signal (additive; treats absent fields as null) ---
  twin_runs:            (map(select(.contract_conformance_status != null)) | length),
  contract_violations:  (map(.contract_violations // 0) | add),
  conformance_pass:     (map(select(.contract_conformance_status=="pass")) | length),
  bench_runs:           (map(select(.benchmark_status != null)) | length),
  bench_regressed:      (map(select(.benchmark_status=="regressed")) | length),
  bench_improved:       (map(select(.benchmark_status=="improved")) | length),
  # latest benchmark value/delta = newest run (by ts) that actually carries a benchmark_status
  bench_latest_value:   ((map(select(.benchmark_status != null)) | sort_by(.ts) | last | .benchmark_value) // null),
  bench_latest_delta:   ((map(select(.benchmark_status != null)) | sort_by(.ts) | last | .benchmark_delta) // null)
}' "$records")"
pass_rate="$(printf '%s' "$agg" | jq -r '(.total - .stranded) as $d | if $d>0 then ((.completed*100/$d)|floor) else 0 end')"

{
  echo "---"
  echo "tags: [type/insights-dashboard]"
  echo "generated: $ts_now"
  echo "---"
  echo
  echo "# Loomwright — Insights"
  echo
  echo "_Generated $ts_now from \`$LOGS_DIR/*.jsonl\` ($run_count session(s)). Regenerate any time with \`/insights\`._"
  echo
  echo "## Summary (work · quality · session performance)"
  printf '%s\n' "$agg" | jq -r '
    "| Metric | Value |",
    "|---|---|",
    "| Sessions | \(.total) |",
    "| Completed | \(.completed) |",
    "| Failed | \(.failed) |",
    "| Stranded close-outs (ended without a session_end; not failures, excluded from the completion rate) | \(.stranded) |",
    "| Self-heal PASS | \(.heal_pass) |",
    "| Self-heal runs (with heal data) | \(.healed) |",
    "| Avg heal iterations (per healed run) | \(if .healed>0 then ((.avg_heal*100|floor)/100) else "—" end) |",
    "| First-pass PASS rate (Phase 4.5 iteration 1) | \(if .first_runs>0 then "\(.first_pass)/\(.first_runs) (\((.first_pass*100/.first_runs)|floor)%)" else "not recorded" end) |",
    "| Findings per item (new, all iterations) | \(if .find_runs>0 then ((.find_total*100/.find_runs|floor)/100) else "not recorded" end) |",
    "| Subtasks completed (total) | \(.subtasks) |",
    "| Files changed (total) | \(.files) |"
  '
  echo "| **Completion rate** | **${pass_rate}%** |"
  echo
  # Wall-clock (iq02 T04) — derived by phase-timing.sh from logged timestamps only
  # (hook-/script-written rows; no model-written duration). session_end's
  # never-written duration_seconds slot is no longer read. A null span renders
  # "not recorded", never 0. Fail-SAFE: a missing helper renders the empty notes.
  echo "## Wall-clock (phases · machine vs owner)"
  echo "_Derived by \`phase-timing.sh\` from hook- and script-written log rows. A span with a missing endpoint shows \"not recorded\", never 0._"
  echo
  wc_tmp="$(mktemp 2>/dev/null)" || wc_tmp=""
  if [ -n "$wc_tmp" ] && [ -n "$SCRIPT_DIR" ] && [ -f "$SCRIPT_DIR/phase-timing.sh" ]; then
    for wc_sid in $(jq -r '.sid' "$records" 2>/dev/null | sort -u); do
      bash "$SCRIPT_DIR/phase-timing.sh" --session "$wc_sid" --logs-dir "$LOGS_DIR" 2>/dev/null \
        | jq -c --arg sid "$wc_sid" '. + {sid:$sid}' >> "$wc_tmp" 2>/dev/null
    done
  fi
  jq -rs '
    def fmt(s): if s == null then "not recorded" else "\((s/60)|floor)m \(s % 60)s" end;
    def med(a): (a | map(select(. != null)) | sort) as $x
      | if ($x|length) == 0 then null else $x[((($x|length) - 1) / 2) | floor] end;
    def p45: (.supervisor.phase45_iterations // []) as $i
      | if ($i|length) == 0 or ($i|any(.seconds == null)) then null else ($i|map(.seconds)|add) end;
    (sort_by([.supervisor.completion.end // "", .supervisor.execute.start // ""] | max)) as $r
    | ($r | last // {}) as $L
    | "| Phase | Median (\($r|length) session(s)) | Latest run |", "|---|---|---|",
      "| Execute (first worker → last subtask_complete) | \(fmt(med($r|map(.supervisor.execute.seconds)))) | \(fmt($L.supervisor.execute.seconds)) |",
      "| Finalize (→ PR created) | \(fmt(med($r|map(.supervisor.finalize.seconds)))) | \(fmt($L.supervisor.finalize.seconds)) |",
      "| Phase 4.5 reviewer iterations (sum) | \(fmt(med($r|map(p45)))) | \(fmt($L|p45)) |",
      "| Completion (→ session_end) | \(fmt(med($r|map(.supervisor.completion.seconds)))) | \(fmt($L.supervisor.completion.seconds)) |"
  ' "${wc_tmp:-/dev/null}" 2>/dev/null
  echo
  # Per-line tolerant (fromjson?): a truncated / non-object line (a killed session's last line)
  # is skipped, never an abort that drops every later item_timing row.
  wc_items="$(cat "$LOGS_DIR"/*.jsonl 2>/dev/null | jq -Rc 'fromjson? | select(type=="object" and .event=="item_timing")' 2>/dev/null)"
  if [ -n "$wc_items" ]; then
    printf '%s\n' "$wc_items" | jq -rs '
      def fmt(s): if s == null then "not recorded" else "\((s/60)|floor)m \(s % 60)s" end;
      # one row per PR: a repeated item_timing for the same pr_url (a log written before closeout
      # became idempotent, or two racing closeouts) keeps its NEWEST row by ts — never by input
      # position, which is `cat *.jsonl` glob order (UUID log names, unrelated to time); pr_url-less
      # rows stay.
      (map(select(.pr_url == null)) + (map(select(.pr_url != null)) | group_by(.pr_url) | map(max_by(.ts // "")))
       | sort_by(.ts // "")) as $items |
      "| /automate item (PR) | Pick → park | Owner | Machine | Owner time exact |", "|---|---|---|---|---|",
      ($items[] | "| \(.pr_url // "—") | \(fmt(.item.pick_to_park.seconds)) | \(fmt(.item.owner_seconds)) | \(fmt(.item.machine_seconds)) | \(if .item.owner_exact_share == null then "not recorded" else "\((.item.owner_exact_share * 100) | floor)%" end) |")
    ' 2>/dev/null
  else
    echo "_No \`item_timing\` events yet — \`/automate\`'s close-out writes one per merged item._"
  fi
  echo
  [ -n "$wc_tmp" ] && rm -f "$wc_tmp" 2>/dev/null
  # System Twin hard signal — only render the section when at least one run reported it.
  twin_runs="$(printf '%s' "$agg" | jq -r '.twin_runs')"
  if [ "${twin_runs:-0}" -gt 0 ]; then
    echo "## System Twin hard signal (contract conformance · benchmark)"
    echo "_Advisory only — never blocks a PR or changes a heal decision. Sourced from the \`session_end\` hard-signal fields; runs that did not report them are omitted from these counts._"
    echo
    printf '%s\n' "$agg" | jq -r '
      "| Metric | Value |",
      "|---|---|",
      "| Runs reporting conformance | \(.twin_runs) |",
      "| Conformance = pass | \(.conformance_pass) |",
      "| Contract violations (total, advisory) | \(.contract_violations) |",
      "| Runs reporting a benchmark | \(.bench_runs) |",
      "| Benchmark regressed / improved | \(.bench_regressed) / \(.bench_improved) |",
      "| Latest benchmark value | \(if .bench_latest_value!=null then (.bench_latest_value|tostring) else "—" end) |",
      "| Latest benchmark delta | \(if .bench_latest_delta!=null then (.bench_latest_delta|tostring) else "—" end) |"
    '
    echo
  fi

  # --- Per-version insights (additive; groups session_end by plugin_version) ---
  # plugin_version is the additive stamp on the session_end event (see
  # docs/RESULT_SCHEMAS.md §"session_end JSONL hard-signal fields"); events
  # without it (older logs) group under "unknown". Columns: runs, heal-PASS
  # rate, avg heal_iterations, avg rubric_score ("M/N" parsed to a percentage).
  echo "## Per-version insights"
  echo "_Sessions grouped by the additive \`plugin_version\` field on \`session_end\` (absent in older logs → \"unknown\"); stranded close-outs are excluded. Computed with jq, never guessed. To curate: \`curate-postmortem.sh retract|supersede --target <key> --reason <text> --confirm\` (churn ledger) / \`write-lessons.sh retract <category> <lesson-text>\` (lessons)._"
  echo
  echo "| Version | Runs | Heal-PASS rate | Avg heal iterations | Avg rubric score |"
  echo "|---|---|---|---|---|"
  jq -s -r '
    map(select((.status=="failed" and .reason=="session_ended_without_completion") | not))
    | group_by(.plugin_version // "unknown")
    | map({
        version:   (.[0].plugin_version // "unknown"),
        runs:      length,
        pass_rate: (((map(select(.heal_decision=="PASS")) | length) * 100 / length) | floor),
        healed:    (map(select(.heal_iterations != null)) | length),
        avg_heal:  ((map(select(.heal_iterations != null) | .heal_iterations) | add // 0)
                    / ((map(select(.heal_iterations != null)) | length) | if . == 0 then 1 else . end)),
        rubric_pcts: [ .[] | .rubric_score | select(. != null) | tostring
                       | capture("^(?<m>[0-9]+)\\s*/\\s*(?<n>[0-9]+)$")
                       | select((.n|tonumber) > 0)
                       | ((.m|tonumber) * 100 / (.n|tonumber)) ]
      })
    | sort_by(.version) | reverse
    | .[]
    | "| \(.version) | \(.runs) | \(.pass_rate)% | \(if .healed>0 then (((.avg_heal*100|floor)/100)|tostring) else "—" end) | \(if (.rubric_pcts|length)>0 then "\(((.rubric_pcts|add) / (.rubric_pcts|length))|floor)%" else "—" end) |"
  ' "$records"
  echo

  # --- Knowledge sources (memory APPLY) — additive; suppressed when no run reports one ---
  # knowledge_sources_used is the additive, flat, lowercase-tag array on the session_end event
  # (v14.28.0+; see docs/RESULT_SCHEMAS.md). Tags arrive already normalized by ks_tag in step 1
  # (vocabulary: session-end-jsonl.md §"Knowledge-source tag vocabulary"). Older logs lack it → [] in the
  # projection. Mirror the System Twin hard-signal precedent: render ONLY when ≥1 run reports a
  # source (no fabricated zeros). Computed with jq, never guessed.
  ks_runs="$(jq -s '[.[]|select((.knowledge_sources_used|length)>0)]|length' "$records")"
  if [ "${ks_runs:-0}" -gt 0 ]; then
    echo "## Knowledge sources (memory APPLY)"
    echo "_Which memory sources runs reported consulting — the additive \`knowledge_sources_used\` array on \`session_end\` (v14.28.0+). Advisory only; absent ⇒ none used. Computed with jq, never guessed._"
    echo
    echo "- **Runs reporting a knowledge source:** $ks_runs of $run_count"
    echo
    echo "**Top source tags**"
    echo
    echo "| Source tag | Runs |"
    echo "|---|---|"
    jq -s -r '[.[]|.knowledge_sources_used[]?] | group_by(.) | map({tag:.[0], n:length}) | sort_by([(-.n), .tag]) | .[] | "| \(.tag) | \(.n) |"' "$records"
    echo
    echo "**Per-version usage**"
    echo
    echo "| Version | Runs with a source |"
    echo "|---|---|"
    jq -s -r 'group_by(.plugin_version // "unknown") | map({v:(.[0].plugin_version // "unknown"), n:([.[]|select((.knowledge_sources_used|length)>0)]|length)}) | sort_by(.v) | reverse | .[] | "| \(.v) | \(.n) |"' "$records"
    echo
  fi

  # --- Eval fitness function (ALWAYS rendered; "no data yet" when absent) ---
  # Reads .supervisor/eval/results.jsonl (one EVAL_RESULT-plus-recorded_at per line; written by
  # run-eval.sh in ST1). pass_rate is a string like "4/6". Only VERIFIED runs (status=="ok") feed the
  # fitness trend — unverified records (status=="unverified", pass_rate "0/0", emitted when the eval
  # could not run) carry a 0/0 that would otherwise misread in the trend as "everything failed"
  # rather than "not measured", so they are filtered out. Records are sorted by recorded_at ascending
  # (defensive — robust to manual reordering of the file), so latest = last line and the trend reads
  # oldest → newest, joined with " → ", bounded to the most recent ~10 points (prefix "… → " if cut).
  echo "## Eval fitness function"
  evf=".supervisor/eval/results.jsonl"
  if [ -f "$evf" ] && [ -s "$evf" ]; then
    eval_rates="$(jq -rs 'map(select(.status=="ok" and (.pass_rate // null))) | sort_by(.recorded_at // "") | .[].pass_rate' "$evf" 2>/dev/null)"
    if [ -n "$eval_rates" ]; then
      eval_latest="$(printf '%s\n' "$eval_rates" | tail -1)"
      eval_total="$(printf '%s\n' "$eval_rates" | grep -c . 2>/dev/null)"; eval_total="${eval_total:-0}"
      eval_trend="$(printf '%s\n' "$eval_rates" | tail -10 | awk 'BEGIN{ORS=""} {if(NR>1)printf " → "; printf "%s",$0}')"
      [ "$eval_total" -gt 10 ] && eval_trend="… → $eval_trend"
      echo "_Deterministic plugin **run scoreboard** — the eval corpus pass-rate, sourced from \`$evf\` (written by \`scripts/run-eval.sh\`). Advisory; computed with jq, never guessed._"
      echo
      echo "- **Latest pass-rate:** $eval_latest"
      echo "- **Trend (oldest → newest):** $eval_trend"
    else
      echo "_No eval runs recorded yet — run \`/supervisor\` or \`scripts/run-eval.sh\`._"
    fi
  else
    echo "_No eval runs recorded yet — run \`/supervisor\` or \`scripts/run-eval.sh\`._"
  fi
  echo

  # --- Heal-signal catch-rate (MEASURE leg — Local Twin Step 2; SUPPRESSED when no data) ---
  # Sourced from .supervisor/heal-signal/results.jsonl (written by scripts/measure-heal-signal.sh,
  # the re-runnable READ-ONLY self-heal confusion-matrix instrument). One append-only trend line
  # per run carries recall_pct (catch-rate), fn/n, coverage_pct, self_heal_share_pct. Labels are
  # CHURN (/pr-postmortem) → the numbers are advisory / DIRECTIONAL, never gating. Mirrors the
  # System-Twin-hard-signal + knowledge-sources precedent: render ONLY when ≥1 run carries a SCORED
  # matrix; otherwise the section is suppressed ENTIRELY (no fabricated zeros, no "no data yet" stub).
  #
  # "Scored" = n>0 (a real matrix with cells), NOT "n>0 AND recall_pct!=null". recall_pct is null
  # whenever tp+fn==0 — a matrix where NO joined PR had a self-heal miss (all clean PASS / FP). That
  # run IS scored data (coverage + self_heal_share are meaningful), so it must still render with
  # recall shown as "n/a" rather than being silently dropped (which could suppress the whole section
  # despite real data). Only truly unscored n=0 rows (empty matrix) are excluded. Trend points are
  # pre-formatted per-record ("X%" or "n/a"), oldest→newest, bounded ~10 points.
  hsf=".supervisor/heal-signal/results.jsonl"
  if [ -f "$hsf" ] && [ -s "$hsf" ]; then
    # STALENESS (checked before any number is shown). The ledger's NEWEST row (by recorded_at,
    # scored or not) is stale when it is older than hs_stale_days, has no parseable recorded_at,
    # names no repo, or names a repo that is not this project: any `tmp.*` name (a test fixture
    # basename), or a name matching none of this checkout's basename, its main checkout's basename
    # (parent of the git common dir — so a worktree reading rows its main checkout wrote is not
    # foreign) and the repo name in the `origin` URL (so a lane clone is not foreign). A stale
    # ledger renders the age, the newest row's repos and the refresh command INSTEAD of numbers —
    # old or fixture-written rows never pass as current. Age is computed in jq (no date(1) dialect).
    hs_stale_days=14
    hs_id_self="$(basename "$GITROOT" 2>/dev/null)"
    hs_id_main="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
    [ -n "$hs_id_main" ] && hs_id_main="$(basename "$(dirname "$hs_id_main")" 2>/dev/null)"
    hs_id_origin="$(git remote get-url origin 2>/dev/null)"
    hs_id_origin="${hs_id_origin%/}"; hs_id_origin="${hs_id_origin%.git}"
    hs_id_origin="${hs_id_origin##*/}"; hs_id_origin="${hs_id_origin##*:}"
    # One TSV line: <age days | unknown> <repos csv> <stale 0|1>. -R + fromjson?: a malformed
    # line is skipped, never aborts the read.
    hs_fresh="$(jq -Rrs --argjson days "$hs_stale_days" --arg s "$hs_id_self" --arg m "$hs_id_main" --arg o "$hs_id_origin" '
      [split("\n")[] | fromjson? | select(type=="object")] | sort_by(.recorded_at // "" | tostring) | last
      | if . == null then empty else
          ((.recorded_at // "" | tostring | fromdateiso8601?) // null) as $t
          | ((.repos // []) | if type=="array" then map(tostring) else [tostring] end) as $r
          | ([$s, $m, $o] | map(select(. != ""))) as $ids
          | ([$r[] | select(startswith("tmp.") or (. as $x | $ids | index([$x]) | not))] | length) as $foreign
          | (if $t == null then null else ((now - $t) / 86400) end) as $age
          | [ (if $age == null then "unknown" else ($age | floor | tostring) end),
              (if ($r | length) == 0 then "(none)" else ($r | join(", ")) end),
              (if $age == null or $age > $days or $foreign > 0 or ($r | length) == 0 then "1" else "0" end) ]
          | @tsv
        end' "$hsf" 2>/dev/null)"
    hs_age="$(printf '%s' "$hs_fresh" | cut -f1)"; hs_repos="$(printf '%s' "$hs_fresh" | cut -f2)"
    hs_stale="$(printf '%s' "$hs_fresh" | cut -f3)"
    # Unreadable newest row ⇒ stale (fail toward NOT showing numbers we cannot date).
    case "${hs_stale:-}" in 0|1) ;; *) hs_stale=1; hs_age="${hs_age:-unknown}"; hs_repos="${hs_repos:-(unreadable)}" ;; esac
    hs_refresh="bash \"${SCRIPT_DIR:-scripts}/measure-heal-signal.sh\""
    # The identity names, deduplicated for display (a plain clone's main checkout is itself).
    hs_ids="$hs_id_self"
    for hs_x in "$hs_id_main" "$hs_id_origin"; do
      [ -n "$hs_x" ] || continue
      case ", $hs_ids, " in *", $hs_x, "*) ;; *) hs_ids="${hs_ids:+$hs_ids, }$hs_x" ;; esac
    done
    # one pre-formatted recall token per SCORED (n>0) record, oldest→newest ("X%" | "n/a").
    hs_recalls="$(jq -rs 'map(select((.n // 0) > 0)) | sort_by(.recorded_at // "") | .[] | (if .recall_pct==null then "n/a" else "\(.recall_pct)%" end)' "$hsf" 2>/dev/null)"
    if [ "$hs_stale" = "1" ]; then
      echo "## Heal-signal catch-rate (MEASURE)"
      echo "_Sourced from \`$hsf\`. Numbers withheld: the ledger is **stale**, so they would not describe this project now._"
      echo
      echo "- **stale** — newest row is ${hs_age} day(s) old (limit ${hs_stale_days}) and names: ${hs_repos} (this project: ${hs_ids:-?})"
      echo "- **Refresh:** \`${hs_refresh}\`"
      echo
    elif [ -n "$hs_recalls" ]; then
      hs_latest="$(jq -rs 'map(select((.n // 0) > 0)) | sort_by(.recorded_at // "") | last' "$hsf" 2>/dev/null)"
      hs_recall="$(printf '%s' "$hs_latest" | jq -r 'if .recall_pct==null then "n/a" else "\(.recall_pct)%" end')"
      hs_fn="$(printf '%s' "$hs_latest" | jq -r '.fn // "—"')"
      hs_n="$(printf '%s' "$hs_latest" | jq -r '.n // "—"')"
      hs_cov="$(printf '%s' "$hs_latest" | jq -r 'if .coverage_pct!=null then "\(.coverage_pct)%" else "—" end')"
      hs_share="$(printf '%s' "$hs_latest" | jq -r 'if .self_heal_share_pct!=null then "\(.self_heal_share_pct)%" else "—" end')"
      hs_total="$(printf '%s\n' "$hs_recalls" | grep -c . 2>/dev/null)"; hs_total="${hs_total:-0}"
      hs_trend="$(printf '%s\n' "$hs_recalls" | tail -10 | awk 'BEGIN{ORS=""} {if(NR>1)printf " → "; printf "%s",$0}')"
      [ "$hs_total" -gt 10 ] && hs_trend="… → $hs_trend"
      echo "## Heal-signal catch-rate (MEASURE)"
      echo "_Self-heal confusion matrix on this repo's own PR history — sourced from \`$hsf\` (written by \`scripts/measure-heal-signal.sh\`). Labels are churn (\`/pr-postmortem\`), so these are **advisory / DIRECTIONAL** — they never gate a PR or change a heal decision. \`recall = n/a\` means a scored run had no ground-truth positives (tp+fn=0). Computed with jq, never guessed._"
      echo
      echo "- **Latest catch-rate (recall):** ${hs_recall}  ·  **False-negatives (missed):** ${hs_fn} of N=${hs_n}"
      echo "- **Coverage:** ${hs_cov} of heal-signal PRs labeled  ·  **Self-heal-lane churn share:** ${hs_share}"
      echo "- **Catch-rate trend (oldest → newest):** ${hs_trend}"
      echo "- **Ledger age:** ${hs_age} day(s)  ·  **Newest row repos:** ${hs_repos}"
      echo
    fi
  fi

  # --- Loop evidence (unattended-quality funnel — ALWAYS rendered; "no data" note when absent) ---
  # BOUNDED summary of the READ-ONLY funnel builder scripts/build-loop-evidence.sh
  # (landed → clean → durable → cheap per run, bucketed into advisory-surface eras).
  # Embeds ONLY the era-buckets table + a one-line funnel headline — NEVER the full
  # per-run table (27+ rows; the dashboard stays skimmable — the pointer line below
  # runs the builder directly for the per-run detail). The builder is itself
  # advisory/always-exit-0; this section mirrors that and is guarded so the dashboard
  # build can NEVER fail because of it: the invocation runs in a `|| true` subshell and
  # ANY degradation (builder missing, unparseable output, zero runs) renders the
  # one-line "no data" note. Convention choice: ALWAYS rendered + degrade note (the
  # Eval-fitness / Token-economics style used by the cheap-to-compute sections), NOT
  # full suppression — suppression exists to avoid fabricated zeros, which a labeled
  # note already avoids.
  echo "## Loop evidence (unattended-quality funnel)"
  le_builder="${SCRIPT_DIR:-}/build-loop-evidence.sh"
  le_jsonl="$(mktemp)"
  if [ -n "${SCRIPT_DIR:-}" ] && [ -f "$le_builder" ]; then
    # --jsonl is the builder's machine contract (type:"run" / "era_bucket" records) —
    # sturdier to consume than scraping its markdown tables. Guarded: never fails the build.
    ( bash "$le_builder" --state-dir "$GITROOT/.supervisor" --jsonl 2>/dev/null || true ) > "$le_jsonl" 2>/dev/null || true
  fi
  le_total="$(jq -s '[.[] | select(type=="object" and .type=="run")] | length' "$le_jsonl" 2>/dev/null)"
  case "${le_total:-}" in ''|*[!0-9]*) le_total=0 ;; esac
  if [ "$le_total" -gt 0 ]; then
    # "verifiably clean" = clean=="yes" EXACTLY — "no (…)" and insufficient_data(...) rows
    # both count against the headline (never inflated by unverifiable runs).
    le_clean="$(jq -s '[.[] | select(type=="object" and .type=="run" and .clean=="yes")] | length' "$le_jsonl" 2>/dev/null)"
    case "${le_clean:-}" in ''|*[!0-9]*) le_clean=0 ;; esac
    # "measured" = runs whose clean stage could actually be evaluated — i.e. clean is
    # anything OTHER than an insufficient_data(...) label (review data existed to say yes
    # or no). Derived from the SAME --jsonl records as the headline so the denominators
    # can never drift apart; the headline keeps the honest all-runs denominator and adds
    # the measured subset parenthetically.
    le_measured="$(jq -s '[.[] | select(type=="object" and .type=="run" and (((.clean // "") | tostring | startswith("insufficient_data")) | not))] | length' "$le_jsonl" 2>/dev/null)"
    case "${le_measured:-}" in ''|*[!0-9]*) le_measured=0 ;; esac
    echo "_Advisory only — never gates a PR or changes a heal decision. Bounded summary of \`scripts/build-loop-evidence.sh\` (the READ-ONLY unattended-quality funnel: **landed → clean → durable → cheap** per run; \"clean\" applies the false-zero rule, so drain-internal fix signals count against a 0-review-round PR). Computed with jq, never guessed._"
    echo
    echo "- **Funnel headline:** $le_clean of $le_total finished runs verifiably clean ($le_clean of $le_measured measured runs — runs with review data; clean = yes, unverifiable runs count as not clean)"
    echo
    echo "**Era buckets** (advisory surfaces: rules seams >=15.1.0, orientation memos >=15.12.0)"
    echo
    echo "| Era | Runs | Landed | Clean | Durable | Avg heal iters | Avg review rounds | fix_cycles | Root-cause class mix | Advisory tokens (compute-spend) |"
    echo "|---|---|---|---|---|---|---|---|---|---|"
    jq -s -r '
      def share($yes; $known): if $known == "0" then "no data" else "\($yes // "-")/\($known // "-")" end;
      def avg($value; $runs): ($value // "-") + (if $runs then " (\($runs) runs)" else "" end);
      [.[] | select(type=="object" and .type=="era_bucket")] | .[]
      | "| \(.era // "-") | \(.runs // "-") | \(share(.landed; .landed_known // .runs)) | \(share(.clean; .clean_known // .runs)) | \(share(.durable; .durable_known // .runs)) | \(avg(.avg_heal_iterations; .avg_heal_iterations_runs)) | \(avg(.avg_review_rounds; .avg_review_rounds_runs)) | \(.fix_cycles // "-") | \(.class_mix // "-") | \(.advisory_tokens // "-") |"
    ' "$le_jsonl" 2>/dev/null
    echo
    echo "- Runs are the finished ones of \`.supervisor/automate/\` run files, plus sessions outside \`/automate\`. Each share is out of the runs where the answer is known; an average says how many runs it is from."
    echo "- **Advisory tokens (compute-spend)** here is a per-era proxy for the COST of running the loop (real usage tokens, else a transcript-byte stand-in — see build-loop-evidence.sh) — it is NOT a measure of how much advisory context was injected. For a per-run CONTEXT-SIZE measure across memos + rules + brain-context, see **Whole-stack advisory budget** under Token economics below — the two are DELIBERATELY DISTINCT and neither supersedes the other."
    echo "- Full per-run funnel table (deliberately NOT inlined — the dashboard stays skimmable): run \`bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/build-loop-evidence.sh\"\` directly (add \`--jsonl\` for machine-readable records)."
  else
    echo "_No loop-evidence data yet (builder unavailable or no runs observable) — finish a run with \`/automate\` or \`/supervisor\`, or run \`bash \"\${CLAUDE_PLUGIN_ROOT}/scripts/build-loop-evidence.sh\"\` directly for the full (labeled) funnel readout._"
  fi
  echo
  rm -f "$le_jsonl" 2>/dev/null

  # --- Feature scorecard (ALWAYS rendered; one-line "unavailable" note on any degradation) ---
  # Render-only view of the READ-ONLY builder scripts/build-feature-scorecard.sh --json (same
  # state dir): one row per feature id with the builder's own numbers and suggested verdict. The
  # feature list and the verdict vocabulary live in the registry + builder only — this section
  # restates neither, it prints what --json returns. Guarded exactly like Loop evidence: a
  # missing builder, unparseable output, status "error" (missing/invalid registry) or a registry
  # with no features all render the unavailable line — NEVER an empty table that reads as an
  # all-clear (a fail-safe reader's empty output must not look clean).
  echo "## Feature scorecard"
  fs_builder="${SCRIPT_DIR:-}/build-feature-scorecard.sh"
  fs_json="$(mktemp)"
  fs_why="builder not found"
  if [ -n "${SCRIPT_DIR:-}" ] && [ -f "$fs_builder" ]; then
    ( bash "$fs_builder" --json --state-dir "$GITROOT/.supervisor" 2>/dev/null || true ) > "$fs_json" 2>/dev/null || true
    fs_why="builder output unreadable"
  fi
  fs_status="$(jq -r 'if type=="object" then (.status // "") else "" end' "$fs_json" 2>/dev/null)"
  fs_total="$(jq -r 'if type=="object" and (.features | type)=="array" then (.features | length) else "" end' "$fs_json" 2>/dev/null)"
  case "${fs_total:-}" in ''|*[!0-9]*) fs_total=0 ;; esac
  if [ "$fs_status" = "error" ]; then
    fs_why="$(jq -r '(.error // "builder reported an error") | tostring | gsub("[\r\n]"; " ")' "$fs_json" 2>/dev/null)"
    fs_why="${fs_why:-builder reported an error}"
  elif [ "$fs_status" = "ok" ] && [ "$fs_total" -eq 0 ]; then
    fs_why="the registry lists no features"
  fi
  if [ "$fs_status" = "ok" ] && [ "$fs_total" -gt 0 ]; then
    echo "_Advisory only — the verdict is a suggestion; nothing here changes a config. Rendered from \`scripts/build-feature-scorecard.sh --json\` over this checkout's \`.supervisor/\` (records outside the retained window are not counted). \`unknown\` cost = no cost record, never 0._"
    echo
    echo "| Feature | Critical | Runs available | Ran | Caught | Catch rate | Cost | Cost per catch | Last fired | Verdict |"
    echo "|---|---|---|---|---|---|---|---|---|---|"
    jq -r '
      def cell: if . == null then "-" else tostring | gsub("[\r\n]"; " ") | gsub("\\|"; "\\|") end;
      .features[] | select(type=="object")
      | "| \(.id | cell) | \(.critical | cell) | \(.runs_available | cell) | \(.ran | cell) | \(.caught | cell) | \(.catch_rate | cell) | \(.cost_total | cell) | \(.cost_per_catch | cell) | \(.last_fired | cell) | \(.verdict | cell) |"
    ' "$fs_json" 2>/dev/null
    echo
    echo "- **Needs an emitter:** $(jq -r '(.needs_emitter // []) | if length == 0 then "none" else map(tostring) | join(", ") end' "$fs_json" 2>/dev/null)"
    echo "- **Unregistered:** $(jq -r '(.unregistered // []) | if length == 0 then "none" else map(tostring) | join(", ") end' "$fs_json" 2>/dev/null)"
  else
    echo "Feature scorecard unavailable — ${fs_why}. Run \`bash \"${SCRIPT_DIR:-scripts}/build-feature-scorecard.sh\"\` directly to see why."
  fi
  echo
  rm -f "$fs_json" 2>/dev/null

  # --- Missing-drain reconciliation (advisory; AC5 — SUPPRESSED when no corpus) ---
  # Surfaces PRs that carried a heal outcome (a `## Outcome` block with a `**PR:**` URL in the
  # done-brief corpus under .supervisor/jobs/done/) but have NO matching review-drain dispatch
  # marker under .supervisor/review-dispatch/ — a possible silently-dropped until-mergeable drain
  # (the #74 incident). READ-ONLY, advisory, NEVER gating. Mirrors the heal-signal / System-Twin
  # suppression precedent: render ONLY when a heal-signal/marker corpus exists; otherwise the
  # section is suppressed ENTIRELY (no fabricated zeros).
  #
  # Reason classification per markerless PR — deliberately NON-accusatory (never a blanket "dropped"):
  #   * opted_out            — ONLY when durable RUN-TIME-recorded opt-out evidence exists for THAT
  #                            PR: a `--no-auto-review` / `auto_review` / suppress line in that run's
  #                            dispatch log (.supervisor/logs/review-pr-dispatch-*<...>.log) OR in
  #                            the job's `## Outcome` block. NEVER inferred from the CURRENT
  #                            .supervisor/config.json (mutable; reflects NOW, not dispatch-time —
  #                            reading it would mislabel a genuine later drop as a deliberate opt-out).
  #                            config.json is NOT read here at all.
  #   * unknown_or_opted_out — the DEFAULT when no marker exists AND no durable run-time evidence is
  #                            available (could be a silent drop OR an unrecorded opt-out — not enough
  #                            to accuse). A genuine silent drop (#74) surfaces here → the signal to
  #                            investigate.
  #   * refused (<regime>)   — the PR HAS a marker, but it is a REFUSAL marker (`regime=` is
  #                            `trusted_root_refused` / `trusted_root_unreadable`, written by
  #                            dispatch-pr-review.sh step 3b): no runner ever ran. A refusal marker is
  #                            NEVER counted as a dispatched drain. Refused PRs are listed whether or
  #                            not a done-brief carries them, so a refusal is never silently dropped
  #                            from this durable report (the desktop/webhook notice is best-effort).
  #
  # Join is by EXACT PR URL — marker bodies are `ts=<ts>\turl=<url>\tregime=<regime>` lines
  # (older markers: `<ts>\t<url>`, no regime ⇒ a started dispatch); we match the full URL with
  # word boundaries so `/pull/7` is never confused with `/pull/72`.
  done_dir=".supervisor/jobs/done"
  dispatch_dir=".supervisor/review-dispatch"
  # Build the heal-signal corpus: (pr_url <TAB> brief_path) for each done-brief whose `## Outcome`
  # block carries a `**PR:**` URL. The `## Outcome` block is the heal-signal (it records
  # heal_decision / heal_iterations). Only briefs WITH such a block + URL are heal-signal PRs.
  md_corpus="$(mktemp)"; md_markers="$(mktemp)"; md_refused="$(mktemp)"
  # NOTE: do NOT glob into a bash array here — under `set -u` an empty nullglob array would be an
  # unbound-variable error (and without nullglob a no-match leaves a literal pattern). `find` is
  # both empty-safe and avoids polluting global shell options for the rest of the script.
  while IFS= read -r b; do
    [ -f "$b" ] || continue
    # Extract the `## Outcome` block (from the heading to the next `## ` or EOF), then the PR URL
    # on its `- **PR:**` line. awk keeps this tolerant of brief ordering.
    pr_url="$(awk '
      /^## Outcome[[:space:]]*$/ {in_o=1; next}
      in_o && /^## / {in_o=0}
      in_o && /\*\*PR:\*\*/ {
        if (match($0, /https?:\/\/[^ ()]+\/pull\/[0-9]+/)) { print substr($0, RSTART, RLENGTH); exit }
      }
    ' "$b" 2>/dev/null)"
    [ -n "$pr_url" ] && printf '%s\t%s\n' "$pr_url" "$b" >> "$md_corpus"
  done < <(find "$done_dir" -maxdepth 1 -type f -name '*.md' 2>/dev/null)
  # Marker bodies → one PR URL per marker (exact url tokens), split by the marker's `regime=`
  # field: a refusal regime goes to md_refused (`<url>\t<regime>`), anything else (pinned,
  # permissive_refused, or an older regime-less marker) to md_markers (a started dispatch).
  while IFS= read -r m; do
    [ -f "$m" ] || continue
    m_regime="$(grep -oE '(^|[[:space:]])regime=[A-Za-z_]+' "$m" 2>/dev/null | head -n 1 | sed 's/.*regime=//')"
    case "$m_regime" in
      trusted_root_refused|trusted_root_unreadable)
        grep -ohE 'https?://[^ ()[:space:]]+/pull/[0-9]+' "$m" 2>/dev/null \
          | while IFS= read -r m_url; do printf '%s\t%s\n' "$m_url" "$m_regime"; done >> "$md_refused" ;;
      *)
        grep -ohE 'https?://[^ ()[:space:]]+/pull/[0-9]+' "$m" 2>/dev/null >> "$md_markers" ;;
    esac
  done < <(find "$dispatch_dir" -maxdepth 1 -type f 2>/dev/null)
  sort -u "$md_markers" -o "$md_markers" 2>/dev/null || true
  sort -u "$md_refused" -o "$md_refused" 2>/dev/null || true
  corpus_count="$(grep -c . "$md_corpus" 2>/dev/null)"; corpus_count="${corpus_count:-0}"
  marker_count="$(grep -c . "$md_markers" 2>/dev/null)"; marker_count="${marker_count:-0}"
  refused_count="$(grep -c . "$md_refused" 2>/dev/null)"; refused_count="${refused_count:-0}"
  # SUPPRESS entirely when there is no heal-signal/marker corpus (no fabricated zeros).
  if [ "$corpus_count" -gt 0 ] || [ "$marker_count" -gt 0 ] || [ "$refused_count" -gt 0 ]; then
    # For each heal-signal PR, decide present/missing by EXACT url match against the marker set,
    # and (for the missing ones) classify the reason.
    md_rows="$(mktemp)"; md_missing=0; md_refused_rows=0
    while IFS="$(printf '\t')" read -r pr brief; do
      [ -n "$pr" ] || continue
      # Exact whole-URL match against the sorted marker set — `/pull/7` ≠ `/pull/72` because
      # grep -x anchors the WHOLE line and -F treats the URL literally.
      if grep -qxF -- "$pr" "$md_markers" 2>/dev/null; then
        continue  # has a dispatch marker → nothing to reconcile
      fi
      # A refusal marker is NOT a dispatched drain: report it as refused (rendered below with
      # the other refused markers, so a corpus PR is never listed twice).
      if awk -F '\t' -v u="$pr" '$1==u {f=1} END {exit (f?0:1)}' "$md_refused" 2>/dev/null; then
        continue
      fi
      md_missing=$((md_missing+1))
      # Classify: opted_out ONLY on durable run-time opt-out evidence for THIS pr.
      reason="unknown_or_opted_out"
      # (a) the job's own `## Outcome` block recorded a DURABLE opt-out. Anchor to
      # specific opt-out FORMS — the `--no-auto-review` flag, or `auto_review` co-occurring
      # with `false` on one line (auto_review: false / auto_review == false). A bare
      # mention of "auto_review" or "suppress" in PROSE is NOT evidence — that would
      # mislabel exactly the #74-class silent-drop (whose Outcome may narrate the word)
      # as a deliberate opt-out, hiding the signal AC5 exists to surface.
      if awk '
        /^## Outcome[[:space:]]*$/ {in_o=1; next}
        in_o && /^## / {in_o=0}
        in_o && (index($0,"--no-auto-review") || (index($0,"auto_review") && index($0,"false"))) {found=1}
        END {exit (found?0:1)}
      ' "$brief" 2>/dev/null; then
        reason="opted_out"
      else
        # (b) that run's dispatch log recorded a DURABLE opt-out line (same anchored forms
        # as (a) — never a bare-word match). Dispatch logs are
        # .supervisor/logs/review-pr-dispatch-*.log; match the ones that mention THIS exact PR url.
        while IFS= read -r lg; do
          [ -f "$lg" ] || continue
          if grep -qF -- "$pr" "$lg" 2>/dev/null \
             && { grep -qF -- '--no-auto-review' "$lg" 2>/dev/null \
                  || grep -qF -- 'false' < <(grep -F -- 'auto_review' "$lg" 2>/dev/null); }; then
            reason="opted_out"; break
          fi
        done < <(find "$LOGS_DIR" -maxdepth 1 -type f -name 'review-pr-dispatch-*.log' 2>/dev/null)
      fi
      printf '| %s | %s | %s |\n' "$pr" "$reason" "$(basename "$brief")" >> "$md_rows"
    done < "$md_corpus"
    # Refused PRs — every refusal marker whose PR has no started-dispatch marker, joined to its
    # done-brief when one carries it (else `—`).
    while IFS="$(printf '\t')" read -r pr r_regime; do
      [ -n "$pr" ] || continue
      grep -qxF -- "$pr" "$md_markers" 2>/dev/null && continue
      r_brief="$(awk -F '\t' -v u="$pr" '$1==u {print $2; exit}' "$md_corpus" 2>/dev/null)"
      if [ -n "$r_brief" ]; then r_brief="$(basename "$r_brief")"; else r_brief="—"; fi
      md_refused_rows=$((md_refused_rows+1))
      printf '| %s | refused (%s) | %s |\n' "$pr" "$r_regime" "$r_brief" >> "$md_rows"
    done < "$md_refused"
    echo "## Missing-drain reconciliation"
    echo "_Advisory only — READ-ONLY, never gates a PR or changes a heal decision. Heal-signal PRs (a \`## Outcome\` block in \`$done_dir/*.md\`) joined against review-drain dispatch markers under \`$dispatch_dir/\`. A markerless PR may be a silently-missed drain (the #74 incident) OR a deliberate opt-out — the reason is classified, never accused. \`opted_out\` requires durable run-time evidence; \`unknown_or_opted_out\` (the default) is the signal to investigate. \`refused (<regime>)\` is a refusal marker (trusted-root change) — no runner ran, a human must review the PR. \`config.json\` is intentionally NOT consulted (mutable; reflects now, not dispatch-time). Computed with grep/awk, never guessed._"
    echo
    echo "- **Heal-signal PRs:** $corpus_count  ·  **Dispatch markers:** $marker_count  ·  **Missing a drain marker:** $md_missing  ·  **Refused (no runner ran):** $md_refused_rows"
    echo
    if [ "$md_missing" -gt 0 ] || [ "$md_refused_rows" -gt 0 ]; then
      echo "| PR (no drain ran) | Reason | Source brief |"
      echo "|---|---|---|"
      sort "$md_rows" 2>/dev/null
    else
      echo "_All heal-signal PRs have a matching review-drain dispatch marker — nothing to reconcile._"
    fi
    echo
    rm -f "$md_rows" 2>/dev/null
  fi
  rm -f "$md_corpus" "$md_markers" "$md_refused" 2>/dev/null

  # --- Brain Context Baseline (DORMANT in v1 — DO NOT wire into the fitness trend) ---
  # Phase 0 of the brain-integration arc emits a SEPARATE history file,
  # .supervisor/eval/brain-baseline.jsonl (written by scripts/brain-baseline-eval.sh), measuring
  # grep-first vs graph-first behavior. Per docs/SPIKES/BRAIN_INTEGRATION_EVOLUTION.md §"Phase 0 —
  # Baseline eval harness", /insights INTENTIONALLY IGNORES this file in v1 so the brain baseline
  # never pollutes the existing eval fitness-function trend above (which reads results.jsonl).
  #
  # This block is FULLY DORMANT in v1: both the heading AND any data render are gated behind the
  # permanently-false guard below, so /insights shows NO empty "Brain Context Baseline" section on
  # the common no-brain repo, and the existing results.jsonl section's behavior is unchanged. To
  # activate later, flip the guard — it then renders the heading + a trend from $brain_baseline —
  # but only once we've decided to surface a brain-lift panel.
  # shellcheck disable=SC2050  # v1: baseline intentionally dormant; guard is permanently false.
  if false; then
    # DEAD in v1 — nothing here runs. Left as the wiring point for a future brain-lift panel;
    # flipping `if false` to a real check is a deliberate, reviewed change, not an accident.
    echo "## Brain Context Baseline"
    echo "_Reserved for the brain-integration baseline (Phase 0). Sourced from a **separate** file"
    echo "(\`.supervisor/eval/brain-baseline.jsonl\`, written by \`scripts/brain-baseline-eval.sh\`)._"
    echo "_**v1: intentionally NOT wired into the eval fitness-function trend** — see"
    echo "\`docs/SPIKES/BRAIN_INTEGRATION_EVOLUTION.md\` §\"Phase 0 — Baseline eval harness\"._"
    brain_baseline=".supervisor/eval/brain-baseline.jsonl"
    : "$brain_baseline"  # placeholder reference only — not read into any trend in v1.
    echo
  fi

  # --- System Twin growth (ALWAYS rendered; "no data yet" when absent) ---
  # contract count = number of .supervisor/twin/contracts/*.md files.
  # growth = cumulative count of .action=="add" provenance entries, grouped by written_at date,
  # rendered as a running total oldest→newest, bounded to ~8 points (prefix "… → " if cut).
  echo "## System Twin growth"
  twin_dir=".supervisor/twin"
  twin_contracts="$twin_dir/contracts"
  twin_prov="$twin_dir/.provenance.jsonl"
  if [ -d "$twin_contracts" ] || [ -f "$twin_prov" ]; then
    contract_count="$(find "$twin_contracts" -maxdepth 1 -type f -name '*.md' 2>/dev/null | grep -c . 2>/dev/null)"; contract_count="${contract_count:-0}"
    growth=""
    if [ -f "$twin_prov" ] && [ -s "$twin_prov" ]; then
      # per-date add counts → cumulative running totals oldest→newest (sort by date defensively).
      growth="$(jq -r 'select(.action=="add")|(.written_at[0:10])' "$twin_prov" 2>/dev/null \
        | sort \
        | uniq -c \
        | awk '{cum+=$1; vals[NR]=cum; n=NR} END{
            start=(n>8 ? n-7 : 1);
            out="";
            for(i=start;i<=n;i++){ if(out!="") out=out" → "; out=out vals[i]; }
            if(n>8) out="… → " out;
            printf "%s", out;
          }')"
    fi
    echo "_System Twin contract store growth — sourced from \`$twin_contracts/*.md\` and \`$twin_prov\`. Computed with jq, never guessed._"
    echo
    if [ -n "$growth" ]; then
      echo "- **Contracts:** $contract_count contracts ($growth)"
    else
      echo "- **Contracts:** $contract_count contracts (no growth history)"
    fi
  else
    echo "_No System Twin contracts recorded yet — the twin store appears as you run \`/supervisor\`._"
  fi
  echo

  echo "## Cost"
  echo "> **Dollar cost is not captured by this plugin.** Billing token/\$ figures live in Claude Code's own transcripts, not in \`.supervisor/\` — run \`npx ccusage@latest\` (daily) or \`npx ccusage@latest session\` (per-session), or Claude Code's \`/cost\`."
  echo "> Separately, **Token economics** (next) is an advisory ledger/proxy rollup from \`.supervisor/logs\` \`token_ledger\` events — it does **not** invent dollar amounts and is not a substitute for ccusage."
  echo

  # --- Token economics (ALWAYS rendered; advisory; degrades when absent) ---
  # Aggregate `"event":"token_ledger"` lines from .supervisor/logs/*.jsonl (see
  # docs/TELEMETRY.md §Token ledger). Field namespace freeze (ST1):
  #   proxy:false + usage/input_tokens/output_tokens/cache_*  → real usage
  #   proxy:true + token_proxy_kind:"transcript_bytes" + token_proxy_transcript_bytes → proxy
  # Reserved (do not require/emit here): graph_context_used.
  # Advisory ONLY — never gates, never non-zero exit; malformed JSONL lines skipped
  # per-line (jq fromjson?); absent ledger → heading + degrade note (Corpus health style).
  echo "## Token economics"
  echo "_Advisory only — never gates a PR or changes a heal decision. Aggregated from \`token_ledger\` lines in \`$LOGS_DIR/*.jsonl\`. Distinguishes **real usage** (\`proxy: false\` + usage/token fields when present) from the **transcript-byte proxy** (\`proxy: true\`, \`token_proxy_kind: transcript_bytes\` — byte counts, **not** tokens, never labelled as tokens). Malformed lines are skipped. Computed with jq, never guessed. Dollar/\$ cost remains the Cost / ccusage note above._"
  echo
  te_lines="$(mktemp)"
  for f in "${files[@]}"; do
    jq -cnR 'inputs | fromjson? // empty | select(type=="object" and .event=="token_ledger")' "$f" 2>/dev/null >> "$te_lines" || true
  done
  te_count="$(grep -c . "$te_lines" 2>/dev/null)"; te_count="${te_count:-0}"
  if [ "$te_count" -eq 0 ]; then
    echo "_No \`token_ledger\` events recorded yet — the ledger fills as SubagentStop telemetry hooks fire (\`emit-token-ledger.sh\`). Until then, use ccusage for \$ (see Cost above)._"
  else
    # Real usage path (proxy == false): per-role totals. cache_read *share* ONLY when at
    # least one real event carries a cache_* field (top-level or under .usage).
    te_real_n="$(jq -s '[.[] | select(.proxy == false)] | length' "$te_lines" 2>/dev/null)"; te_real_n="${te_real_n:-0}"
    te_proxy_n="$(jq -s '[.[] | select(.proxy == true)] | length' "$te_lines" 2>/dev/null)"; te_proxy_n="${te_proxy_n:-0}"
    echo "- **Ledger events:** $te_count  ·  **Real usage (\`proxy: false\`):** $te_real_n  ·  **Proxy (\`proxy: true\`):** $te_proxy_n"
    echo
    if [ "$te_real_n" -gt 0 ]; then
      echo "**Real usage (per role)** — \`proxy: false\`"
      echo
      echo "| Role (agent_type) | Events | Input tokens | Output tokens |"
      echo "|---|---|---|---|"
      jq -s -r '
        def role: (if (.agent_type|type)=="string" and .agent_type!="" then .agent_type else "(unknown)" end);
        def n($x): if $x == null then 0 elif ($x|type)=="number" then $x else 0 end;
        def inp: n(.input_tokens // .usage.input_tokens // null);
        def out: n(.output_tokens // .usage.output_tokens // null);
        [.[] | select(.proxy == false)]
        | group_by(role)
        | map({
            role: (.[0]|role),
            n: length,
            input: (map(inp)|add),
            output: (map(out)|add)
          })
        | sort_by(.role)
        | .[]
        | "| \(.role) | \(.n) | \(.input) | \(.output) |"
      ' "$te_lines" 2>/dev/null
      echo
      # cache_read share of (cache_read+cache_creation+input): omit unless a cache field is present.
      # This is NOT Anthropic "cache hit rate" — input_tokens may already include cache_read.
      te_cache_line="$(jq -s -r '
        def n($x): if $x == null then 0 elif ($x|type)=="number" then $x else 0 end;
        # Presence check: parentheses around (.usage|has(...)) are required — jq "|" binds
        # looser than "and", so bare `.usage|has(k) and .usage.k != null` wrongly evaluates
        # `.usage.k` in the usage-object context (looks for nested .usage.usage.k).
        def has_cache:
          ((has("cache_read_input_tokens") and .cache_read_input_tokens != null)
           or (has("cache_creation_input_tokens") and .cache_creation_input_tokens != null)
           or (((.usage|type)=="object") and (
                ((.usage|has("cache_read_input_tokens")) and (.usage.cache_read_input_tokens != null))
                or ((.usage|has("cache_creation_input_tokens")) and (.usage.cache_creation_input_tokens != null))
              )));
        def cache_read: n(.cache_read_input_tokens // .usage.cache_read_input_tokens // null);
        def cache_create: n(.cache_creation_input_tokens // .usage.cache_creation_input_tokens // null);
        def inp: n(.input_tokens // .usage.input_tokens // null);
        [.[] | select(.proxy == false)] as $real
        | ($real | map(select(has_cache)) | length) as $with
        | if $with == 0 then empty
          else
            ($real | map(cache_read) | add) as $cr
            | ($real | map(cache_create) | add) as $cc
            | ($real | map(inp) | add) as $in
            | (($cr + $cc + $in) | if . == 0 then 1 else . end) as $den
            | "- **cache_read share of (cache_read+cache_creation+input)** (real usage only; not Anthropic hit-rate): \((($cr * 100 / $den)|floor))% (cache_read=\($cr) / denom=\($cr+$cc+$in))"
          end
      ' "$te_lines" 2>/dev/null)"
      if [ -n "$te_cache_line" ]; then
        echo "$te_cache_line"
        echo
      fi
    else
      echo "_No real-usage (\`proxy: false\`) ledger lines — SubagentStop payloads typically lack usage fields today; see the proxy section below._"
      echo
    fi
    if [ "$te_proxy_n" -gt 0 ]; then
      echo "**Transcript-byte proxy (per role)** — \`proxy: true\` (byte counts, **not** tokens)"
      echo
      echo "| Role (agent_type) | Events | Transcript bytes |"
      echo "|---|---|---|"
      jq -s -r '
        def role: (if (.agent_type|type)=="string" and .agent_type!="" then .agent_type else "(unknown)" end);
        def nbytes: (if (.token_proxy_transcript_bytes|type)=="number" then .token_proxy_transcript_bytes else 0 end);
        [.[] | select(.proxy == true)]
        | group_by(role)
        | map({
            role: (.[0]|role),
            n: length,
            bytes: (map(nbytes)|add)
          })
        | sort_by(.role)
        | .[]
        | "| \(.role) | \(.n) | \(.bytes) |"
      ' "$te_lines" 2>/dev/null
      te_proxy_bytes="$(jq -s '[.[] | select(.proxy == true) | (.token_proxy_transcript_bytes // 0) | numbers] | add // 0' "$te_lines" 2>/dev/null)"
      echo
      echo "- **Proxy events:** $te_proxy_n  ·  **Total transcript bytes:** ${te_proxy_bytes:-0}  ·  **kind:** transcript_bytes"
      echo
    else
      echo "_No proxy (\`proxy: true\`) ledger lines in this corpus._"
      echo
    fi
  fi

  # --- Whole-stack advisory budget (per-run TOTAL context size — ST-4 addition) ---
  # DISTINCT from the "Advisory tokens (compute-spend)" column in the Loop-evidence era-bucket
  # table above (build-loop-evidence.sh's `advisory_tokens` — a per-era COST proxy for running
  # the loop; it says nothing about how much advisory context was injected). This subsection
  # aggregates the additive `advisory_total` field emitted by emit-token-ledger.sh: a per-run
  # TOTAL size (bytes) of the advisory context actually assembled from memos + rules +
  # brain-context, reported against a documented soft target. Advisory only — never gates,
  # never invents a number; absent ⇒ degrade note (Corpus health / Token economics style).
  echo "### Whole-stack advisory budget (per-run TOTAL, bytes)"
  echo "_DISTINCT from the **Advisory tokens (compute-spend)** column in the Loop-evidence era-bucket table above — that column is a per-era proxy for the COST of running the loop, not a context-size measure. This aggregates the additive \`advisory_total\` field on \`token_ledger\` events (emitted by \`emit-token-ledger.sh\` from \`LOOMWRIGHT_ADVISORY_TOTAL_BYTES\` when a read seam exports it) — a per-run TOTAL size (bytes) of the advisory context assembled from memos + rules + brain-context. Advisory only — never gates a PR or changes a heal decision; reported against a documented soft target (\`ADVISORY_BUDGET_TARGET_BYTES\`, default 20000, env-overridable). Computed with jq, never guessed._"
  echo
  ADVISORY_BUDGET_TARGET_BYTES="${ADVISORY_BUDGET_TARGET_BYTES:-20000}"
  case "$ADVISORY_BUDGET_TARGET_BYTES" in ''|*[!0-9]*) ADVISORY_BUDGET_TARGET_BYTES=20000 ;; esac
  at_count=0
  if [ -s "$te_lines" ]; then
    at_count="$(jq -s '[.[] | select(has("advisory_total"))] | length' "$te_lines" 2>/dev/null)"
    case "$at_count" in ''|*[!0-9]*) at_count=0 ;; esac
  fi
  if [ "$at_count" -eq 0 ]; then
    echo "_No \`advisory_total\` events recorded yet — the field fills in once a read seam exports \`LOOMWRIGHT_ADVISORY_TOTAL_BYTES\` before a SubagentStop fires (see emit-token-ledger.sh). Until then this budget cannot be reported; the Loop-evidence \"Advisory tokens (compute-spend)\" column above remains a DIFFERENT (cost) measure and is not a substitute._"
  else
    at_latest="$(jq -s 'map(select(has("advisory_total"))) | sort_by(.ts // "") | last | .advisory_total' "$te_lines" 2>/dev/null)"
    at_avg="$(jq -s '[.[] | select(has("advisory_total")) | .advisory_total] | (add / length) | floor' "$te_lines" 2>/dev/null)"
    at_max="$(jq -s '[.[] | select(has("advisory_total")) | .advisory_total] | max' "$te_lines" 2>/dev/null)"
    at_over="$(jq -s --argjson t "$ADVISORY_BUDGET_TARGET_BYTES" '[.[] | select(has("advisory_total")) | select(.advisory_total > $t)] | length' "$te_lines" 2>/dev/null)"
    echo "- **Events with \`advisory_total\`:** $at_count  ·  **Latest:** ${at_latest:-—} bytes  ·  **Avg:** ${at_avg:-—} bytes  ·  **Max:** ${at_max:-—} bytes"
    echo "- **Target:** ≤${ADVISORY_BUDGET_TARGET_BYTES} bytes/run (soft, advisory; override via \`ADVISORY_BUDGET_TARGET_BYTES\`)  ·  **Over target:** ${at_over:-0} of $at_count event(s)"
  fi
  echo

  # --- Per-item cost (automate-speed/03) — read-token-ledger.sh --per-item ---
  # What each /automate item cost, per phase, in REAL per-message transcript usage. The
  # sibling reader renders the table (the same one its CLI prints), called the same way
  # as phase-timing.sh above. This builder takes no arguments, so the transcripts resolve
  # through the reader's own order: LOOMWRIGHT_CC_PROJECTS_DIR, else Claude Code's default
  # projects directory (read-token-ledger.sh header). Only the most recent
  # PER_ITEM_COST_RUNS RUNS (default 3, by run id) are costed — each reads every
  # transcript its items resolve to. Run files are `.supervisor/automate/<run_id>.md`; a
  # dotted name is a sidecar (`.supervisor-result.md`, …) and is skipped. A `--parallel`
  # wave's lane files `<run_id>-L<n>.md` are NOT separate selections: they belong to run
  # <run_id> and are costed right after its parent file (L-number order), where the reader
  # marks each lane-picked parent item `picked in lane <run_id>-L<n>` (selecting by glob
  # order once let a parent's own lanes crowd the parent out, or the reverse). Fail-SAFE,
  # "not recorded, never 0": a missing reader or no run file renders a note, and an item
  # with no transcript / no usage in its window gets a no-number row plus the note below.
  PER_ITEM_COST_RUNS="${PER_ITEM_COST_RUNS:-3}"
  case "$PER_ITEM_COST_RUNS" in
    ''|*[!0-9]*|????*) PER_ITEM_COST_RUNS=3 ;;
    *) PER_ITEM_COST_RUNS=$((10#$PER_ITEM_COST_RUNS)) ;;
  esac
  echo "### Per-item cost (real usage)"
  echo "_What each \`/automate\` item cost, and in which phase — **real usage** summed from the per-message \`message.usage\` in Claude Code's own transcripts (each message counted once, by \`message.id\`), rendered by \`read-token-ledger.sh --per-item\` (the same table its CLI prints). DISTINCT from the ledger rollup above: the proxy ledger is never mixed in, and no dollar figure is shown. Most recent ${PER_ITEM_COST_RUNS} run(s) by run id, each with its \`--parallel\` lane files (\`<run_id>-L<n>.md\`) — a parent item a lane picked reads \`picked in lane <run_id>-L<n>\` and is costed in that lane's table; override via \`PER_ITEM_COST_RUNS\`. Advisory only — never gates a PR, a run, or a heal decision._"
  echo
  pic_runs=()
  for pic_f in .supervisor/automate/*.md; do
    case "$(basename "$pic_f" .md)" in *.*) continue ;; esac
    pic_runs+=("$pic_f")
  done
  if [ -z "$SCRIPT_DIR" ] || [ ! -f "$SCRIPT_DIR/read-token-ledger.sh" ]; then
    echo "_Per-item cost unavailable — \`read-token-ledger.sh\` is not next to this builder; no number is shown rather than a guessed one._"
  elif [ "$PER_ITEM_COST_RUNS" -eq 0 ]; then
    echo "_Per-item cost not computed — \`PER_ITEM_COST_RUNS=0\`._"
  elif [ ${#pic_runs[@]} -eq 0 ]; then
    echo "_No \`/automate\` run file in \`.supervisor/automate/\` to cost yet._"
  else
    pic_err="$(mktemp 2>/dev/null)" || pic_err="/dev/null"
    # run ids (a lane file's -L<n> stripped), most recent PER_ITEM_COST_RUNS by id
    pic_sel="$(for pic_f in "${pic_runs[@]}"; do basename "$pic_f" .md; done \
      | sed -E 's/-L[0-9]+$//' | env LC_ALL=C sort -u | tail -n "$PER_ITEM_COST_RUNS")"
    while IFS= read -r pic_id; do
      [ -n "$pic_id" ] || continue
      # the parent file first, then its lane files in L-number order
      while IFS= read -r pic_f; do
        [ -n "$pic_f" ] || continue
        bash "$SCRIPT_DIR/read-token-ledger.sh" --per-item "$pic_f" --root "$GITROOT" 2>>"$pic_err" </dev/null
        echo
      done < <( { [ -f ".supervisor/automate/$pic_id.md" ] && printf '0\t%s\n' ".supervisor/automate/$pic_id.md"
                  for pic_l in ".supervisor/automate/$pic_id"-L*.md; do
                    pic_n="${pic_l##*-L}"; pic_n="${pic_n%.md}"
                    # leading-paren pattern: bash 3.2 ends the <( ) at a bare ')' (`/bin/bash -n`)
                    case "$pic_n" in (''|*[!0-9]*) continue ;; esac
                    printf '%s\t%s\n' "$pic_n" "$pic_l"
                  done; } | sort -n | cut -f2- )
    done <<< "$pic_sel"
    echo "_**Phase rows need not add up to the item row:** an item's Wall and tokens span pick to park, while time and tokens in the gaps between phase boundaries belong to no phase._"
    echo
    pic_notx="$(grep -c 'per-item: no_transcripts' "$pic_err" 2>/dev/null)"
    case "$pic_notx" in ''|*[!0-9]*) pic_notx=0 ;; esac
    if [ "$pic_notx" -gt 0 ]; then
      echo "_**No transcripts:** $pic_notx item(s) above resolved to no Claude Code transcript (the sessions the run file names have no transcript under the projects directory — removed, or never recorded). Those rows show **no number**, never a 0 that would read as a cheap item._"
      echo
    fi
    pic_nouse="$(grep -c 'per-item: no_usage_in_window' "$pic_err" 2>/dev/null)"
    case "$pic_nouse" in ''|*[!0-9]*) pic_nouse=0 ;; esac
    if [ "$pic_nouse" -gt 0 ]; then
      echo "_**No usage in window:** $pic_nouse item(s) above have transcripts, but none holds a usage record between the item's pick and its end (the work ran in a session the run file does not name, or its transcript was truncated). Those rows show **no number**, never a 0 that would read as a cheap item._"
      echo
    fi
    [ "$pic_err" = "/dev/null" ] || rm -f "$pic_err" 2>/dev/null
  fi

  # --- Per-session context size (largest transcript) — twin-remediation/08 item 2 ---
  # Groups the SAME transcript-byte proxy lines the per-role table above sums, but by the
  # ledger's `session_id` (the plugin session id during a Supervisor run, else the Claude
  # Code uuid — emit-token-ledger.sh's join key), so a session whose context never reset
  # stands out. The measure is the LARGEST transcript any ledger line recorded in the
  # session, NOT a sum: each line is a snapshot of a transcript that only grows, the hook
  # fires repeatedly per thread, and when a subagent's own transcript is not on disk the
  # emitter measures the session transcript instead (its `transcript_bytes()` fallback), so
  # one file shows up under many agent ids — on this repo's ledger a sum over-counted one
  # session about 200x (1.7 GB summed vs an 8.6 MB largest transcript). The maximum is
  # immune to all three.
  # Real-usage (`proxy: false`) lines are tokens — spend, not size — and are never mixed
  # in; a session that has only those is reported as "not sized", never as 0.
  # Threshold: ADVISORY starting value — never gates, never a default for anything (item
  # 07's ledger study was abandoned). 3000000 bytes sits just under the p90 of per-session
  # largest transcripts on this repo's own ledger when it shipped (147 sessions: p50 ≈ 0.9
  # MB, p75 ≈ 2.0 MB, p90 ≈ 3.2 MB, max ≈ 15 MB), so it flags roughly the top tenth.
  # Env override SESSION_CONTEXT_THRESHOLD_BYTES; non-numeric or over-long → the default.
  SESSION_CONTEXT_THRESHOLD_BYTES="${SESSION_CONTEXT_THRESHOLD_BYTES:-3000000}"
  case "$SESSION_CONTEXT_THRESHOLD_BYTES" in
    ''|*[!0-9]*|????????????????*) SESSION_CONTEXT_THRESHOLD_BYTES=3000000 ;;
    *) SESSION_CONTEXT_THRESHOLD_BYTES=$((10#$SESSION_CONTEXT_THRESHOLD_BYTES)) ;;
  esac
  echo "### Per-session context size (largest transcript, bytes)"
  echo "_How large the biggest transcript in each session grew — a session whose context never resets costs more on every turn without ever failing. Per session: the largest transcript size any proxy ledger line recorded (byte counts, **not** tokens; a maximum, not a sum, because the same growing transcript is snapshotted many times). Advisory only — never gates a PR, a run, or a heal decision. The threshold is a starting value near the p90 of this plugin's own ledger; override via \`SESSION_CONTEXT_THRESHOLD_BYTES\`._"
  echo
  sc_json=""
  if [ -s "$te_lines" ]; then
    sc_json="$(jq -s -c --argjson t "$SESSION_CONTEXT_THRESHOLD_BYTES" '
      def sid: if (.session_id|type)=="string" and .session_id!="" then .session_id else "(unknown)" end;
      # Nearest-rank percentile over an ascending array.
      def pct($q): if length==0 then null else .[((($q*length)|ceil) - 1) | if . < 0 then 0 else . end] end;
      [.[] | select(type=="object")] as $all
      | [$all[] | select(.proxy==true and (.token_proxy_transcript_bytes|type)=="number" and .token_proxy_transcript_bytes >= 0)] as $p
      | ($p | map(sid) | unique) as $sized
      | ($all | map(select(.proxy==false) | sid) | unique | map(select(. as $s | ($sized | index($s)) == null)) | length) as $real_only
      | ($p | group_by(sid)
            | map({sid: (.[0]|sid), events: length, peak: (map(.token_proxy_transcript_bytes) | max | floor)})
            | sort_by(-.peak, .sid)) as $s
      | ($s | map(.peak) | sort) as $v
      | {n: ($s|length), over: ($s | map(select(.peak > $t)) | length),
         p50: ($v|pct(0.5)), p90: ($v|pct(0.9)), max: ($v|max), real_only: $real_only,
         top: ($s[0:5])}
    ' "$te_lines" 2>/dev/null)"
  fi
  sc_n="$(printf '%s' "$sc_json" | jq -r '.n // empty' 2>/dev/null)"
  case "$sc_n" in ''|*[!0-9]*) sc_n="" ;; esac
  if [ ! -s "$te_lines" ]; then
    echo "_No per-session data — no \`token_ledger\` events recorded yet (see the note above)._"
  elif [ -z "$sc_n" ]; then
    echo "_Per-session sizes could not be computed from the ledger lines — no number is shown rather than a guessed one._"
  else
    sc_real_only="$(printf '%s' "$sc_json" | jq -r '.real_only // 0' 2>/dev/null)"
    case "$sc_real_only" in ''|*[!0-9]*) sc_real_only=0 ;; esac
    if [ "$sc_n" -eq 0 ]; then
      echo "_No transcript-byte (proxy) ledger lines — no session can be sized in bytes._"
    else
      printf '%s' "$sc_json" | jq -r --argjson t "$SESSION_CONTEXT_THRESHOLD_BYTES" '
        "- **Sessions sized:** \(.n)  ·  **Median (p50):** \(.p50) bytes  ·  **p90:** \(.p90) bytes  ·  **Largest:** \(.max) bytes",
        "- **Threshold:** >\($t) bytes (advisory starting value)  ·  **Over threshold:** \(.over) of \(.n) session(s)",
        "",
        "| Session | Ledger lines | Largest transcript (bytes) | Over threshold |",
        "|---|---|---|---|",
        (.top[] | "| \(.sid) | \(.events) | \(.peak) | \(if .peak > $t then "yes" else "—" end) |"),
        ""' 2>/dev/null
      sc_over="$(printf '%s' "$sc_json" | jq -r '.over // 0' 2>/dev/null)"
      case "$sc_over" in ''|*[!0-9]*) sc_over=0 ;; esac
      if [ "$sc_over" -gt 0 ]; then
        echo "- **Remedy:** split long runs at a natural checkpoint (PR opened, phase done) — start a fresh session, catch up with \`/handoff\`, and resume with \`/supervisor --continue\` (or re-run \`/automate\`, which resumes its run file)."
      else
        echo "- No session over the threshold."
      fi
    fi
    if [ "$sc_real_only" -gt 0 ]; then
      echo "- **Not sized here:** $sc_real_only session(s) have only real-usage (\`proxy: false\`) lines — tokens measure spend, not transcript size, and no per-session token threshold is defined."
    fi
  fi
  echo
  rm -f "$te_lines" 2>/dev/null

  echo "## Recent sessions"
  echo "| Session | Status | Self-heal | Rubric | Subtasks | Files | Twin (conformance / Δ) | PR |"
  echo "|---|---|---|---|---|---|---|---|"
  jq -s -r 'sort_by(.ts) | reverse | .[]
    | (if .contract_conformance_status!=null then .contract_conformance_status else "—" end) as $conf
    | (if .benchmark_delta!=null then (.benchmark_delta|tostring) else "—" end) as $delta
    | "| \(.sid) | \(.status) | \(.heal_decision // "—") (\(.heal_iterations // "—")) | \(.rubric_score // "—") | \(.subtasks_completed // "—") | \(.files_changed // "—") | \($conf) / \($delta) | \(if .pr_url!="" then "[PR](\(.pr_url))" else "—" end) |"' "$records"
  echo

  # --- Corpus health (curation advisory — ALWAYS rendered; degrades per-corpus) ---
  # One best-effort line per knowledge corpus: the churn ledger (.supervisor/postmortem/results.jsonl),
  # the lessons store (.supervisor/memory/LESSONS.md + .lessons-provenance.jsonl), the rules store
  # (.agent/rules/*.json), and the orientation-memo store (.agent/orientation/*.md). Advisory ONLY —
  # never gates anything and NEVER causes a non-zero exit; absent corpora degrade to an "absent" note
  # (or a single "(no corpora found)" line ONLY when ALL FOUR corpora — churn ledger, lessons, rules,
  # orientation — are absent/empty; any one present corpus suppresses the message so it can never
  # co-render with a populated decay/entry line for a sibling corpus), malformed
  # JSONL/JSON lines are skipped per-line/per-object (jq `fromjson? // empty` / per-object try), never
  # crash. FLAG ONLY — this section never deletes, retracts, or supersedes anything; it is a read-only
  # snapshot for a human (or `/dreaming`) to act on via the dedicated curation verbs.
  #
  # Record shapes are the cross-subtask curation contract — key ONLY off these, never off prose:
  #   * a curation record in the churn ledger has `source == "curation"`; "curated" counts DISTINCT
  #     present, non-empty string `target_key` values (jq has() presence discipline — an explicit
  #     null target_key is NOT curated).
  #   * a lessons retraction is a provenance line with `action == "retract"`.
  # Staleness: churn `ts` older than CHURN_STALE_DAYS (env, default 180; non-numeric → 180) is stale;
  # lessons `<!-- last_verified=... -->` older than LESSON_STALE_DAYS (env, default 90 — same default
  # as read-lessons.sh) is stale. Missing/unparseable timestamps count as FRESH (fail-open, matching
  # read-lessons.sh). ISO→epoch mirrors read-lessons.sh's iso_to_epoch (GNU `date -d`, then BSD
  # `date -u -j -f`), with a numeric-validation guard (stat-flavor lesson: succeed-with-garbage +
  # `set -u` arithmetic silently corrupts counts).
  #
  # DECAY (ST-4 addition — flag only, never auto-delete):
  #   * rules (.agent/rules/*.json): a rule carries no `head_sha`/basis to re-resolve — its only decay
  #     signal is AGE. `provenance.added` older than RULES_STALE_DAYS (env, default 180; non-numeric
  #     → 180) is a decay candidate. Missing/unparseable `provenance.added` counts as FRESH (fail-open,
  #     same discipline as the churn/lessons blocks above).
  #   * orientation (.agent/orientation/*.md): a memo's basis IS its `head_sha` — this reads the SAME
  #     line-1 header read-orientation.sh parses (tolerant of both the legacy 3-field and current
  #     4-field header shapes; see read-orientation.sh's own header comment for the field-order
  #     rationale). A memo is a decay candidate when EITHER (a) `head_sha` no longer resolves to a
  #     commit in this repo's history (`git cat-file -e <sha>^{commit}` fails — e.g. a rewritten/rebased
  #     history orphaned the basis; read-orientation.sh's OWN `git log <sha>..HEAD` staleness check
  #     degrades to "fresh-unknown" on the same failure, so this dashboard-only decay flag is the one
  #     place that surfaces an orphaned basis) OR (b) `written_at` age exceeds ORIENTATION_STALE_DAYS
  #     (env, default 180; non-numeric → 180). Missing/unparseable fields count as FRESH (fail-open).
  #   Both counts are best-effort UPPER BOUNDS (like the churn/lessons figures above) — a human decides
  #   whether to act via the dedicated `add-rule.sh --retract` / `add-orientation.sh --retract` verbs;
  #   this section never calls them.
  echo "## Corpus health"
  echo "_Advisory curation snapshot of the knowledge corpora — the churn ledger (\`.supervisor/postmortem/results.jsonl\`), the lessons store (\`.supervisor/memory/LESSONS.md\` + provenance), the rules store (\`.agent/rules/*.json\`), and the orientation-memo store (\`.agent/orientation/*.md\`). Best-effort counts: malformed lines/objects are skipped, absent corpora degrade to a note, and this section never gates anything — it FLAGS decay candidates only, it never deletes/retracts/supersedes anything (use \`add-rule.sh --retract\` / \`add-orientation.sh --retract\` / \`write-lessons.sh retract\` for that, human-gated). Curated/retracted/decayed figures are raw recorded directives or best-effort computed upper bounds, not chain-validated net effects. Computed with jq, never guessed._"
  echo
  ch_ledger=".supervisor/postmortem/results.jsonl"
  ch_lessons=".supervisor/memory/LESSONS.md"
  ch_prov=".supervisor/memory/.lessons-provenance.jsonl"
  ch_rules_dir=".agent/rules"
  ch_orient_dir=".agent/orientation"
  # Defensive: the script already exits early without jq (top of file), but keep this section
  # self-contained so a future refactor can't silently turn it into a crash path.
  if ! command -v jq >/dev/null 2>&1; then
    echo "(jq unavailable — corpus health skipped)"
  else
    CHURN_STALE_DAYS="${CHURN_STALE_DAYS:-180}"
    case "$CHURN_STALE_DAYS" in ''|*[!0-9]*) CHURN_STALE_DAYS=180 ;; esac
    LESSON_STALE_DAYS="${LESSON_STALE_DAYS:-90}"
    case "$LESSON_STALE_DAYS" in ''|*[!0-9]*) LESSON_STALE_DAYS=90 ;; esac
    RULES_STALE_DAYS="${RULES_STALE_DAYS:-180}"
    case "$RULES_STALE_DAYS" in ''|*[!0-9]*) RULES_STALE_DAYS=180 ;; esac
    ORIENTATION_STALE_DAYS="${ORIENTATION_STALE_DAYS:-180}"
    case "$ORIENTATION_STALE_DAYS" in ''|*[!0-9]*) ORIENTATION_STALE_DAYS=180 ;; esac
    ch_now="$(date -u +%s 2>/dev/null || echo 0)"
    case "$ch_now" in ''|*[!0-9]*) ch_now=0 ;; esac    # ch_now=0 → cutoffs go negative → everything reads FRESH (fail-open)
    # Presence probes for the two curatable-any-time corpora (rules/orientation), computed UP
    # FRONT so the "(no corpora found)" gate below can require ALL FOUR corpora absent — this is
    # the fix for the co-render bug (bot-review HIGH-3): the message used to gate on churn+lessons
    # only, so a populated rules/orientation decay line could render directly beneath it.
    ch_rules_present=0
    shopt -s nullglob 2>/dev/null || true
    ch_rule_precheck=("$ch_rules_dir"/*.json)
    [ ${#ch_rule_precheck[@]} -gt 0 ] && ch_rules_present=1
    ch_orient_present=0
    if [ -d "$ch_orient_dir" ]; then
      ch_orient_precheck="$(find "$ch_orient_dir" -maxdepth 1 -type f -name '*.md' ! -name 'README.md' 2>/dev/null | head -1)"
      [ -n "$ch_orient_precheck" ] && ch_orient_present=1
    fi
  if [ ! -f "$ch_ledger" ] && [ ! -f "$ch_lessons" ] && [ "$ch_rules_present" -eq 0 ] && [ "$ch_orient_present" -eq 0 ]; then
    echo "(no corpora found)"
  else
    # (1) churn ledger — entries / curated / stale in one per-line-tolerant jq pass.
    if [ -f "$ch_ledger" ]; then
      ch_cutoff=$(( ch_now - CHURN_STALE_DAYS * 86400 ))
      churn_line="$(jq -rnR --argjson cutoff "$ch_cutoff" '
        [inputs | fromjson? // empty] as $recs
        | ($recs | map(select(type=="object")) | map(select((.source == "curation") | not))) as $data
        | ($recs
            | map(select(type=="object"
                         and (.source == "curation")
                         and has("target_key")
                         and (.target_key | type == "string")
                         and (.target_key != "")))
            | map(.target_key) | unique | length) as $curated
        | ($data
            | map( select(type=="object")
                   | (.ts // null)
                   | select(type=="string")
                   | (fromdateiso8601? // null)
                   | values
                   | select(. < $cutoff) )
            | length) as $stale
        | "\($data | length) entries, \($curated) curation targets (retracted/superseded), \($stale) stale"
      ' "$ch_ledger" 2>/dev/null)"
      if [ -n "$churn_line" ]; then
        echo "- churn ledger: $churn_line (>${CHURN_STALE_DAYS}d)"
      else
        echo "- churn ledger: unreadable (skipped)"
      fi
    else
      echo "- churn ledger: absent"
    fi
    # (2) lessons — entry lines from LESSONS.md, retractions from provenance, staleness from trailers.
    if [ -f "$ch_lessons" ]; then
      lessons_entries="$(grep -c '^- \[' "$ch_lessons" 2>/dev/null)"
      case "$lessons_entries" in ''|*[!0-9]*) lessons_entries=0 ;; esac
      lessons_retracted=0
      # NOTE: this "retracted" count is a RAW count of retract provenance records — an upper
      # bound, NOT chain-validated like read-lessons.sh's last-action-wins walk.
      if [ -f "$ch_prov" ]; then
        lessons_retracted="$(jq -nR '[inputs | fromjson? // empty | select(type=="object" and .action == "retract")] | length' "$ch_prov" 2>/dev/null)"
        case "$lessons_retracted" in ''|*[!0-9]*) lessons_retracted=0 ;; esac
      fi
      lessons_stale=0
      lesson_stale_secs=$(( LESSON_STALE_DAYS * 86400 ))
      while IFS= read -r ch_line; do
        lv="$(printf '%s' "$ch_line" | sed -nE 's/.*<!--.*last_verified=([^ ]+).*-->.*/\1/p')"
        [ -n "$lv" ] || continue   # no trailer → fresh
        lv_epoch="$(date -d "$lv" +%s 2>/dev/null || true)"
        [ -n "$lv_epoch" ] || lv_epoch="$(date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$lv" +%s 2>/dev/null || true)"
        case "$lv_epoch" in ''|*[!0-9]*) lv_epoch="" ;; esac   # unparseable/garbage → fresh
        if [ -n "$lv_epoch" ] && [ "$ch_now" -gt 0 ] && [ $(( ch_now - lv_epoch )) -gt "$lesson_stale_secs" ]; then
          lessons_stale=$((lessons_stale+1))
        fi
      done < <(grep '^- \[' "$ch_lessons" 2>/dev/null)
      echo "- lessons: ${lessons_entries} entries, ${lessons_retracted} retracted, ${lessons_stale} stale (>${LESSON_STALE_DAYS}d)"
    else
      echo "- lessons: absent"
    fi
    # (3) rules — entry count / decay candidates. Rules carry no head_sha/basis to re-resolve
    # (unlike orientation memos), so the only decay signal is AGE of provenance.added.
    shopt -s nullglob 2>/dev/null || true
    ch_rule_files=("$ch_rules_dir"/*.json)
    if [ ${#ch_rule_files[@]} -gt 0 ]; then
      rules_cutoff=$(( ch_now - RULES_STALE_DAYS * 86400 ))
      rules_line="$(jq -rs --argjson cutoff "$rules_cutoff" '
        ( [ .[] | (if type=="array" then .[]? else empty end) ] ) as $all
        | ($all | map(select(type=="object"))) as $objs
        | ($objs | length) as $n
        | ($objs
            | map( (.provenance.added // null)
                   | select(type=="string")
                   | (fromdateiso8601? // null)
                   | values
                   | select(. < $cutoff) )
            | length) as $decayed
        | "\($n) entries, \($decayed) decayed"
      ' "${ch_rule_files[@]}" 2>/dev/null)"
      if [ -n "$rules_line" ]; then
        echo "- rules: $rules_line (age >${RULES_STALE_DAYS}d; flag only, never auto-deleted)"
      else
        echo "- rules: unreadable (skipped)"
      fi
    else
      echo "- rules: absent"
    fi
    # (4) orientation — entry count / decay candidates. A memo's basis IS its head_sha; decay
    # is EITHER an unresolvable head_sha (orphaned basis — e.g. rewritten history) OR
    # written_at age exceeding ORIENTATION_STALE_DAYS. Header parse mirrors read-orientation.sh's
    # own per-key sed extraction (tolerant of both the legacy 3-field and current 4-field header).
    if [ -d "$ch_orient_dir" ]; then
      orient_entries=0
      orient_decayed=0
      orient_stale_secs=$(( ORIENTATION_STALE_DAYS * 86400 ))
      while IFS= read -r ofile; do
        [ -f "$ofile" ] || continue
        orient_entries=$((orient_entries + 1))
        ohline="$(head -n 1 "$ofile" 2>/dev/null)"
        o_written_at="$(printf '%s' "$ohline" | sed -nE 's/^<!-- written_at: ([^|]+) \|.*-->$/\1/p' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        o_head_sha="$(printf '%s' "$ohline" | sed -nE 's/^<!-- written_at: [^|]+ \| head_sha: ([^|]+) \|.*-->$/\1/p' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
        o_decayed=0
        if [ -n "$o_head_sha" ] && ! git cat-file -e "${o_head_sha}^{commit}" 2>/dev/null; then
          o_decayed=1   # basis no longer resolves (e.g. rewritten/rebased history)
        fi
        if [ "$o_decayed" -eq 0 ] && [ -n "$o_written_at" ]; then
          ow_epoch="$(date -d "$o_written_at" +%s 2>/dev/null || true)"
          [ -n "$ow_epoch" ] || ow_epoch="$(date -u -j -f "%Y-%m-%dT%H:%M:%SZ" "$o_written_at" +%s 2>/dev/null || true)"
          case "$ow_epoch" in ''|*[!0-9]*) ow_epoch="" ;; esac   # unparseable/garbage → fresh
          if [ -n "$ow_epoch" ] && [ "$ch_now" -gt 0 ] && [ $(( ch_now - ow_epoch )) -gt "$orient_stale_secs" ]; then
            o_decayed=1
          fi
        fi
        [ "$o_decayed" -eq 1 ] && orient_decayed=$((orient_decayed + 1))
      done < <(find "$ch_orient_dir" -maxdepth 1 -type f -name '*.md' ! -name 'README.md' 2>/dev/null)
      if [ "$orient_entries" -gt 0 ]; then
        echo "- orientation: ${orient_entries} entries, ${orient_decayed} decayed (unresolvable head_sha or age >${ORIENTATION_STALE_DAYS}d; flag only, never auto-deleted)"
      else
        echo "- orientation: 0 memos"
      fi
    else
      echo "- orientation: absent"
    fi
  fi
  fi
  echo

  echo "## View in Obsidian (optional)"
  echo "Point an Obsidian vault at \`.supervisor/\` (or symlink \`.supervisor/insights\` into a vault). With the **Dataview** plugin this renders as a live, sortable board:"
  echo '```dataview'
  echo "TABLE status, rubric_score, heal_iterations, files_changed, pr_url"
  echo 'FROM "insights/runs"'
  echo "SORT created DESC"
  echo '```'
  echo
  echo "_These files are plain markdown — readable anywhere (GitHub, any editor); Obsidian just makes them interactive._"
} > "$OUT/dashboard.md"

echo "build-insights: wrote $OUT/dashboard.md + $run_count run note(s) under $RUNS/"
exit 0
