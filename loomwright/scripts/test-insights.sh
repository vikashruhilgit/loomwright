#!/usr/bin/env bash
# test-insights.sh — self-tests for build-insights.sh (v14.7.0). Runs in isolated temp repos
# (never touches the real .supervisor). Exit 0 = all pass, 1 = any failure.
#
# Covers: no-logs no-op, dashboard aggregation (counts / completed-failed split / completion
# rate), per-run note generation, missing-field tolerance, the COST stub, the System Twin
# hard-signal aggregation (contract conformance + benchmark) including a backward-compat case
# where NO run carries the new flat fields, the per-version insights table (plugin_version
# present / absent-groups-under-"unknown" / mixed), the knowledge-sources aggregation
# (present / absent-suppressed / mixed-corpus, v14.33.0), the Corpus health advisory
# section (churn-ledger + lessons counts, curation/retract records, staleness thresholds,
# absent-corpora degradation, malformed-line tolerance, CHURN_STALE_DAYS override),
# the Token economics advisory section (token_ledger real vs proxy rollup, absent degrade,
# malformed-line skip; per-session largest-transcript size vs the advisory threshold, its
# remedy line, and the honest no-data notes), and the Loop evidence section (data path with strict clean=="yes"
# headline counting over the all-runs denominator plus the measured-subset parenthetical
# + era table + pointer line and NO inlined per-run table; no-usable-records,
# builder-absent, and garbage-emitting-builder degradations — all rendering the one-line
# "no data" note without ever failing the dashboard build), and per-line tolerance of a
# truncated / non-object session-log line (session_end + item_timing readers), the heal-signal
# staleness readout (an old, undatable, repo-less or foreign newest row ⇒ stale + age + repos +
# refresh command instead of numbers; a worktree or lane clone of this project is not foreign),
# and the Feature scorecard section (rows == build-feature-scorecard.sh --json; a missing /
# invalid / empty registry, absent builder or garbage output ⇒ the unavailable line, no table).

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD="$HERE/build-insights.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
# days_ago <n> — an ISO-8601 UTC stamp n days before now (jq, so no date(1) dialect). Heal-signal
# fixtures are dated relative to now: a fixed date ages past the dashboard's staleness limit.
days_ago() { jq -nr --argjson d "$1" '(now - ($d * 86400)) | floor | todate'; }
# FRESH_TS — the "fresh" stamp for every fixture field an age threshold reads (churn `ts`, rules
# `provenance.added`): 30 days before now, so it stays under every 90/180-day limit whatever the
# date the suite runs on. A hard-coded recent date ages past those limits and fails later (the
# 2026-06-01 fixtures went stale on 2026-11-28). The deliberately stale stamps stay 2020-01-01.
FRESH_TS="$(days_ago 30)"
# mkrepo_named <name> — a committed git repo at <fresh tmp dir>/<name>, printed. The heal-signal
# section compares a ledger row's repos with the checkout basename, and a bare mktemp dir is
# itself named tmp.* (which the section always treats as a fixture name).
mkrepo_named() {
  local d; d="$(mktemp -d)/$1"; mkdir -p "$d"
  ( cd "$d" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i ) >/dev/null 2>&1
  printf '%s' "$d"
}

echo "== 1. no logs (friendly no-op) =="
N="$(mktemp -d)"; ( cd "$N" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
out="$( cd "$N" && bash "$BUILD" 2>&1 )"; rc=$?
{ [ "$rc" -eq 0 ] && grep -q "no session logs" < <(printf '%s' "$out"); } && ok "exits 0 with friendly message" || no "no-logs case wrong (rc=$rc)"
[ ! -f "$N/.supervisor/insights/dashboard.md" ] && ok "no dashboard written when no logs" || no "dashboard written with no logs"
rm -rf "$N"

echo "== 2. dashboard aggregation + tolerance =="
T="$(mktemp -d)"; ( cd "$T" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$T/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"rubric_score":"7/7","subtasks_completed":4,"files_changed":9,"pr_url":"https://x/1"}' > "$T/.supervisor/logs/sess-a.jsonl"
# sess-b deliberately omits rubric_score / subtasks_completed / files_changed (older-log shape)
printf '%s\n' '{"ts":"2026-06-02T10:00:00Z","event":"session_end","status":"failed","heal_decision":"PASS","heal_iterations":2}' > "$T/.supervisor/logs/sess-b.jsonl"
( cd "$T" && bash "$BUILD" >/dev/null 2>&1 )

# NOTE: sess-a and sess-b above carry NONE of the System Twin flat fields — so this whole "== 2 =="
# block doubles as the all-twin-fields-absent backward-compat case (asserted below).
d="$T/.supervisor/insights/dashboard.md"
[ -f "$d" ] && ok "dashboard.md created" || no "dashboard.md missing"
grep -qF "| Sessions | 2 |" "$d" 2>/dev/null && ok "counts 2 sessions" || no "session count wrong"
grep -qF "| Completed | 1 |" "$d" 2>/dev/null && grep -qF "| Failed | 1 |" "$d" 2>/dev/null && ok "completed/failed split correct" || no "completed/failed split wrong"
grep -q "50%" "$d" 2>/dev/null && ok "completion rate = 50%" || no "completion rate wrong"
grep -q "ccusage" "$d" 2>/dev/null && ok "cost stub points to ccusage" || no "cost stub missing"
[ -f "$T/.supervisor/insights/runs/sess-a.md" ] && [ -f "$T/.supervisor/insights/runs/sess-b.md" ] && ok "per-run notes written" || no "per-run notes missing"
grep -qF 'rubric_score: "7/7"' "$T/.supervisor/insights/runs/sess-a.md" 2>/dev/null && ok "run-A frontmatter carries rubric_score" || no "run-A frontmatter wrong"
# Per-run frontmatter always carries plugin_version; older logs (no plugin_version) render "unknown".
grep -qF 'plugin_version: unknown' "$T/.supervisor/insights/runs/sess-a.md" 2>/dev/null && ok "run-A (older log) frontmatter carries plugin_version: unknown" || no "run-A missing plugin_version: unknown"
if grep -q "^rubric_score:" "$T/.supervisor/insights/runs/sess-b.md" 2>/dev/null; then no "run-B invented an absent rubric field"; else ok "run-B omits absent fields (tolerant, no crash)"; fi
grep -q '```dataview' "$d" 2>/dev/null && ok "dashboard includes the Obsidian/Dataview fence" || no "dataview fence missing"
order="$(awk '/^\| Session \|/{t=1;next} t&&/sess-b/{print "b";exit} t&&/sess-a/{print "a";exit}' "$d")"
[ "$order" = "b" ] && ok "recent-sessions sorted newest-first (sess-b before sess-a)" || no "recent-sessions order wrong (got: ${order:-none})"
# Backward-compat: with NO run carrying twin fields, the optional hard-signal section must be SUPPRESSED
# (no fabricated zeros) yet the dashboard must still render fully.
if grep -q "## System Twin hard signal" "$d" 2>/dev/null; then no "twin section appeared with no twin fields present"; else ok "twin section suppressed when no run reports it (backward-compat)"; fi
grep -q "^## Summary" "$d" 2>/dev/null && grep -q "^## Recent sessions" "$d" 2>/dev/null && ok "dashboard still renders fully with zero twin fields" || no "dashboard incomplete in twin-absent case"
# Per-run notes for twin-absent runs must NOT invent the hard-signal frontmatter keys.
if grep -q "^contract_conformance_status:" "$T/.supervisor/insights/runs/sess-a.md" 2>/dev/null; then no "run-A invented absent contract_conformance_status"; else ok "run-A omits absent twin fields (tolerant)"; fi
# Knowledge sources: sess-a/sess-b carry NO knowledge_sources_used → section must be suppressed.
if grep -q "## Knowledge sources" "$d" 2>/dev/null; then no "ks section appeared with no sources"; else ok "ks section suppressed when no run reports a source"; fi
rm -rf "$T"

echo "== 3. System Twin hard-signal aggregation =="
S="$(mktemp -d)"; ( cd "$S" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$S/.supervisor/logs"
# tw-a: clean conformance + improved benchmark (older ts)
printf '%s\n' '{"ts":"2026-06-01T09:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"rubric_score":"5/5","contract_conformance_status":"pass","contract_violations":0,"benchmark_status":"improved","benchmark_metric":"build_seconds","benchmark_value":42,"benchmark_delta":-3}' > "$S/.supervisor/logs/tw-a.jsonl"
# tw-b: advisory violations + regressed benchmark (newest ts → drives "latest" value/delta)
printf '%s\n' '{"ts":"2026-06-03T09:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":0,"contract_conformance_status":"advisory_violations","contract_violations":2,"benchmark_status":"regressed","benchmark_metric":"build_seconds","benchmark_value":50,"benchmark_delta":5}' > "$S/.supervisor/logs/tw-b.jsonl"
# tw-c: an older-shape run with NONE of the twin fields (mixed corpus — must not break aggregation)
printf '%s\n' '{"ts":"2026-06-02T09:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$S/.supervisor/logs/tw-c.jsonl"
( cd "$S" && bash "$BUILD" >/dev/null 2>&1 )
sd="$S/.supervisor/insights/dashboard.md"
grep -q "## System Twin hard signal" "$sd" 2>/dev/null && ok "twin section rendered when runs report it" || no "twin section missing"
grep -qF "| Runs reporting conformance | 2 |" "$sd" 2>/dev/null && ok "twin_runs counts only reporting runs (2 of 3)" || no "twin_runs wrong"
grep -qF "| Conformance = pass | 1 |" "$sd" 2>/dev/null && ok "conformance pass count = 1" || no "conformance pass count wrong"
grep -qF "| Contract violations (total, advisory) | 2 |" "$sd" 2>/dev/null && ok "total contract violations = 2" || no "contract violations sum wrong"
grep -qF "| Benchmark regressed / improved | 1 / 1 |" "$sd" 2>/dev/null && ok "benchmark regressed/improved = 1/1" || no "benchmark regressed/improved wrong"
grep -qF "| Latest benchmark value | 50 |" "$sd" 2>/dev/null && ok "latest benchmark value = newest run (50)" || no "latest benchmark value wrong"
grep -qF "| Latest benchmark delta | 5 |" "$sd" 2>/dev/null && ok "latest benchmark delta = newest run (5)" || no "latest benchmark delta wrong"
# Recent-sessions hard-signal column present and populated for a twin run, "—" for the absent one.
grep -qF "| pass / -3 |" "$sd" 2>/dev/null && ok "recent table shows conformance/Δ for a twin run" || no "recent twin column wrong"
grep -qE "tw-c .*\| — / — \|" "$sd" 2>/dev/null && ok "recent table shows — / — for the twin-absent run" || no "recent twin-absent column wrong"
# Per-run frontmatter carries the twin fields for a reporting run, omits them for the absent run.
grep -qF "contract_conformance_status: advisory_violations" "$S/.supervisor/insights/runs/tw-b.md" 2>/dev/null && ok "run-tw-b frontmatter carries contract_conformance_status" || no "run-tw-b twin frontmatter missing"
if grep -q "^contract_conformance_status:" "$S/.supervisor/insights/runs/tw-c.md" 2>/dev/null; then no "run-tw-c invented absent twin field"; else ok "run-tw-c omits absent twin fields"; fi
rm -rf "$S"

echo "== 4. Eval fitness + Twin growth sections (present) =="
E="$(mktemp -d)"; ( cd "$E" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$E/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$E/.supervisor/logs/sess-e.jsonl"
# eval results.jsonl: deliberately written OUT OF FILE ORDER + one unverified record, to exercise
# (a) the status=="ok" filter — the unverified 0/0 (emitted when an eval could not run) must NOT
#     pollute the fitness trend (it would misread as "everything failed" vs "not measured"); and
# (b) the recorded_at sort — the trend must read oldest→newest regardless of append/file order.
# Note status is "ok" (what run-eval.sh actually emits), not "verified".
mkdir -p "$E/.supervisor/eval"
{
  printf '%s\n' '{"schema_version":1,"pass_rate":"5/6","status":"ok","recorded_at":"2026-06-03T10:00:00Z"}'
  printf '%s\n' '{"schema_version":1,"pass_rate":"0/0","status":"unverified","recorded_at":"2026-06-03T12:00:00Z"}'
  printf '%s\n' '{"schema_version":1,"pass_rate":"4/4","status":"ok","recorded_at":"2026-06-02T10:00:00Z"}'
  printf '%s\n' '{"schema_version":1,"pass_rate":"6/6","status":"ok","recorded_at":"2026-06-04T10:00:00Z"}'
} > "$E/.supervisor/eval/results.jsonl"
# twin store: 3 contract files + provenance with adds across 2 dates
mkdir -p "$E/.supervisor/twin/contracts"
echo "a" > "$E/.supervisor/twin/contracts/sub-a.md"
echo "b" > "$E/.supervisor/twin/contracts/sub-b.md"
echo "c" > "$E/.supervisor/twin/contracts/sub-c.md"
{
  printf '%s\n' '{"action":"add","subsystem":"sub-a","written_at":"2026-06-01T09:00:00Z"}'
  printf '%s\n' '{"action":"add","subsystem":"sub-b","written_at":"2026-06-01T09:05:00Z"}'
  printf '%s\n' '{"action":"add","subsystem":"sub-c","written_at":"2026-06-02T09:00:00Z"}'
} > "$E/.supervisor/twin/.provenance.jsonl"
out="$( cd "$E" && bash "$BUILD" 2>&1 )"; rc=$?
ed="$E/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (sections present case)" || no "build rc != 0 (present case, rc=$rc)"
grep -q "^## Eval fitness function" "$ed" 2>/dev/null && ok "Eval fitness section present" || no "Eval fitness section missing"
grep -qF "6/6" "$ed" 2>/dev/null && ok "latest pass-rate 6/6 appears" || no "latest pass-rate missing"
grep -qF "4/4 → 5/6 → 6/6" "$ed" 2>/dev/null && ok "eval trend arrow chain present (sorted oldest→newest by recorded_at, out-of-order file)" || no "eval trend chain wrong"
# the unverified 0/0 record must be filtered out of the Eval fitness section (status=="ok" only).
evsec="$(sed -n '/^## Eval fitness function/,/^## System Twin growth/p' "$ed" 2>/dev/null)"
grep -qF "0/0" < <(printf '%s' "$evsec") && no "unverified 0/0 leaked into the eval fitness trend" || ok "unverified 0/0 excluded from eval fitness trend (status==ok filter)"
grep -qF "Latest pass-rate:** 6/6" < <(printf '%s' "$evsec") && ok "latest pass-rate = newest by recorded_at (6/6)" || no "latest pass-rate not newest-by-recorded_at"
grep -q "^## System Twin growth" "$ed" 2>/dev/null && ok "System Twin growth section present" || no "Twin growth section missing"
grep -qF "3 contracts" "$ed" 2>/dev/null && ok "contract count (3) appears" || no "contract count wrong"
grep -qF "(2 → 3)" "$ed" 2>/dev/null && ok "twin growth cumulative arrow present" || no "twin growth arrow wrong"
rm -rf "$E"

echo "== 5. Eval + Twin sections degrade gracefully (absent) =="
A="$(mktemp -d)"; ( cd "$A" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$A/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$A/.supervisor/logs/sess-x.jsonl"
out="$( cd "$A" && bash "$BUILD" 2>&1 )"; rc=$?
ad="$A/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (sections absent case)" || no "build rc != 0 (absent case, rc=$rc)"
grep -q "^## Eval fitness function" "$ad" 2>/dev/null && ok "Eval fitness heading present when absent" || no "Eval fitness heading missing (absent)"
grep -qF "No eval runs recorded yet" "$ad" 2>/dev/null && ok "Eval no-data line rendered" || no "Eval no-data line missing"
grep -q "^## System Twin growth" "$ad" 2>/dev/null && ok "Twin growth heading present when absent" || no "Twin growth heading missing (absent)"
grep -qF "No System Twin contracts recorded yet" "$ad" 2>/dev/null && ok "Twin no-data line rendered" || no "Twin no-data line missing"
grep -q "^## Summary" "$ad" 2>/dev/null && grep -q "^## Cost" "$ad" 2>/dev/null && ok "dashboard still renders fully (absent case)" || no "dashboard incomplete (absent case)"
rm -rf "$A"

echo "== 6. Per-version insights (plugin_version grouping) =="
V="$(mktemp -d)"; ( cd "$V" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$V/.supervisor/logs"
# pv-a + pv-b: SAME plugin_version (14.24.0) — one heal-PASS rubric 5/5, one FAIL rubric 5/10
# → expected row: runs=2, heal-PASS rate=50%, avg heal=(1+3)/2=2, avg rubric=(100%+50%)/2=75%
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"rubric_score":"5/5","plugin_version":"14.24.0"}' > "$V/.supervisor/logs/pv-a.jsonl"
printf '%s\n' '{"ts":"2026-06-02T10:00:00Z","event":"session_end","status":"failed","heal_decision":"FAIL","heal_iterations":3,"rubric_score":"5/10","plugin_version":"14.24.0"}' > "$V/.supervisor/logs/pv-b.jsonl"
# pv-c: NO plugin_version (older-log shape) — MUST group under "unknown" (mixed corpus)
printf '%s\n' '{"ts":"2026-06-03T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":2}' > "$V/.supervisor/logs/pv-c.jsonl"
( cd "$V" && bash "$BUILD" >/dev/null 2>&1 )
vd="$V/.supervisor/insights/dashboard.md"
grep -q "^## Per-version insights" "$vd" 2>/dev/null && ok "per-version section rendered" || no "per-version section missing"
grep -qF "| Version | Runs | Heal-PASS rate | Avg heal iterations | Avg rubric score |" "$vd" 2>/dev/null && ok "per-version table header present" || no "per-version table header wrong"
grep -qF "| 14.24.0 | 2 | 50% | 2 | 75% |" "$vd" 2>/dev/null && ok "14.24.0 row aggregates correctly (2 runs, 50% PASS, avg heal 2, avg rubric 75%)" || no "14.24.0 row wrong"
grep -qF "| unknown | 1 | 100% | 2 | — |" "$vd" 2>/dev/null && ok "absent plugin_version groups under \"unknown\"" || no "unknown row wrong"
grep -qF "plugin_version: 14.24.0" "$V/.supervisor/insights/runs/pv-a.md" 2>/dev/null && ok "run pv-a per-run frontmatter carries explicit plugin_version: 14.24.0" || no "pv-a per-run plugin_version wrong"
# Existing sections must be untouched by the additive per-version section.
grep -q "^## Summary" "$vd" 2>/dev/null && grep -q "^## Recent sessions" "$vd" 2>/dev/null && ok "dashboard still renders fully with per-version section" || no "dashboard incomplete with per-version section"
rm -rf "$V"

echo "== 7. Knowledge sources aggregation =="
K="$(mktemp -d)"; ( cd "$K" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$K/.supervisor/logs"
# ks-a: three sources incl project_memory (14.33.0)
printf '%s\n' '{"ts":"2026-06-10T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"plugin_version":"14.33.0","knowledge_sources_used":["project_memory","lessons:testing","brain_context"]}' > "$K/.supervisor/logs/ks-a.jsonl"
# ks-b: one source, project_memory (14.33.0)
printf '%s\n' '{"ts":"2026-06-11T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":0,"plugin_version":"14.33.0","knowledge_sources_used":["project_memory"]}' > "$K/.supervisor/logs/ks-b.jsonl"
# ks-c: old log — NO field, NO plugin_version (mixed corpus → "unknown", 0 with a source)
printf '%s\n' '{"ts":"2026-06-12T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$K/.supervisor/logs/ks-c.jsonl"
( cd "$K" && bash "$BUILD" >/dev/null 2>&1 )
kd="$K/.supervisor/insights/dashboard.md"
grep -q "## Knowledge sources (memory APPLY)" "$kd" 2>/dev/null && ok "knowledge sources section rendered when runs report a source" || no "knowledge sources section missing"
grep -qF "**Runs reporting a knowledge source:** 2 of 3" "$kd" 2>/dev/null && ok "runs-reporting count = 2 of 3" || no "runs-reporting count wrong"
grep -qF "| project_memory | 2 |" "$kd" 2>/dev/null && ok "top tag project_memory counted across ks-a + ks-b (2)" || no "top tag project_memory wrong"
grep -qF -- "- **Knowledge sources:** project_memory, lessons:testing, brain_context" "$K/.supervisor/insights/runs/ks-a.md" 2>/dev/null && ok "ks-a per-run body lists its knowledge sources" || no "ks-a per-run body wrong"
if grep -q "^knowledge_sources_used:" "$K/.supervisor/insights/runs/ks-c.md" 2>/dev/null; then no "ks-c invented absent knowledge_sources_used frontmatter"; else ok "ks-c omits absent knowledge_sources_used frontmatter"; fi
grep -qF "| unknown | 0 |" "$kd" 2>/dev/null && ok "per-version usage shows 0 runs-with-a-source for unknown (ks-c)" || no "per-version unknown usage wrong"
rm -rf "$K"

echo "== 8. Heal-signal catch-rate (MEASURE leg, Local Twin Step 2) =="
# Rendered case: a session log (so a dashboard is written) + a heal-signal trend ledger carrying
# two SCORED matrices (recall 0 → 33) plus one n=0 record that MUST be filtered out of "latest".
# The checkout is named `x` and the rows are days old, so the ledger is fresh and names this project.
H="$(mkrepo_named x)"
mkdir -p "$H/.supervisor/logs" "$H/.supervisor/heal-signal"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$H/.supervisor/logs/h-a.jsonl"
{
  printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":8,"tp":0,"fp":0,"fn":6,"tn":2,"recall_pct":0,"false_positive_pct":0,"self_heal_share_pct":54,"coverage_pct":10}\n' "$(days_ago 3)"
  printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":7,"tp":1,"fp":1,"fn":2,"tn":3,"recall_pct":33,"false_positive_pct":25,"self_heal_share_pct":40,"coverage_pct":50}\n' "$(days_ago 2)"
  printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":0,"recall_pct":null}\n' "$(days_ago 1)"
} > "$H/.supervisor/heal-signal/results.jsonl"
( cd "$H" && bash "$BUILD" >/dev/null 2>&1 )
hd="$H/.supervisor/insights/dashboard.md"
grep -q "## Heal-signal catch-rate (MEASURE)" "$hd" 2>/dev/null && ok "heal-signal section rendered when a scored matrix exists" || no "heal-signal section missing"
grep -qF "**Latest catch-rate (recall):** 33%" "$hd" 2>/dev/null && ok "latest catch-rate = 33% (n=0 record filtered out)" || no "latest catch-rate wrong"
grep -qF "**False-negatives (missed):** 2 of N=7" "$hd" 2>/dev/null && ok "latest FN = 2 of N=7" || no "latest FN wrong"
grep -qF "**Coverage:** 50%" "$hd" 2>/dev/null && ok "latest coverage = 50%" || no "latest coverage wrong"
grep -qF "0% → 33%" "$hd" 2>/dev/null && ok "catch-rate trend 0% → 33% (oldest → newest)" || no "trend wrong"
grep -q "^## Summary" "$hd" 2>/dev/null && ok "dashboard still renders fully with the heal-signal section" || no "dashboard incomplete with heal-signal section"
grep -qF -- "- **Ledger age:** 1 day(s)  ·  **Newest row repos:** x" "$hd" 2>/dev/null && ok "fresh ledger prints its age and the newest row's repos" || no "fresh ledger age/repos line missing: $(grep -F 'Ledger age' "$hd")"
if grep -qF -- "- **stale**" "$hd" 2>/dev/null; then no "a fresh, own-repo ledger was marked stale"; else ok "a fresh, own-repo ledger is not marked stale"; fi
rm -rf "$(dirname "$H")"

echo "== 9. Heal-signal section suppressed when no scored data =="
# (a) ledger with ONLY an n=0 record → no scored matrix → section suppressed.
H2="$(mkrepo_named x)"   # fresh + own repo, so only the n=0 rule can suppress the section
mkdir -p "$H2/.supervisor/logs" "$H2/.supervisor/heal-signal"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$H2/.supervisor/logs/h-a.jsonl"
printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":0,"recall_pct":null}\n' "$(days_ago 1)" > "$H2/.supervisor/heal-signal/results.jsonl"
( cd "$H2" && bash "$BUILD" >/dev/null 2>&1 )
if grep -q "## Heal-signal catch-rate" "$H2/.supervisor/insights/dashboard.md" 2>/dev/null; then no "section appeared with only an n=0 record"; else ok "section suppressed when only unscored (n=0) records exist"; fi
rm -rf "$(dirname "$H2")"
# (b) no ledger file at all → section suppressed, dashboard still renders.
H3="$(mktemp -d)"; ( cd "$H3" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$H3/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$H3/.supervisor/logs/h-a.jsonl"
( cd "$H3" && bash "$BUILD" >/dev/null 2>&1 )
hd3="$H3/.supervisor/insights/dashboard.md"
if grep -q "## Heal-signal catch-rate" "$hd3" 2>/dev/null; then no "section appeared with no ledger file"; else ok "section suppressed when no ledger file exists"; fi
grep -q "^## Summary" "$hd3" 2>/dev/null && ok "dashboard renders normally with no heal-signal ledger" || no "dashboard broken with no ledger"
rm -rf "$H3"

echo "== 10. Heal-signal renders a SCORED matrix with recall=n/a (tp+fn=0, not dropped) =="
# A scored run (n>0) where NO joined PR had a self-heal miss → recall_pct is null. This IS data
# (coverage + self_heal_share are meaningful), so the section must render with recall "n/a" rather
# than be silently dropped (the PR #73 review #2 finding). Mixed with a normal scored run to also
# assert the trend shows the n/a point.
H4="$(mkrepo_named x)"
mkdir -p "$H4/.supervisor/logs" "$H4/.supervisor/heal-signal"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$H4/.supervisor/logs/h-a.jsonl"
{
  printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":7,"tp":1,"fp":1,"fn":2,"tn":3,"recall_pct":33,"self_heal_share_pct":40,"coverage_pct":50}\n' "$(days_ago 2)"
  printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":5,"tp":0,"fp":1,"fn":0,"tn":4,"recall_pct":null,"self_heal_share_pct":20,"coverage_pct":60}\n' "$(days_ago 1)"
} > "$H4/.supervisor/heal-signal/results.jsonl"
( cd "$H4" && bash "$BUILD" >/dev/null 2>&1 )
h4d="$H4/.supervisor/insights/dashboard.md"
grep -q "## Heal-signal catch-rate (MEASURE)" "$h4d" 2>/dev/null && ok "section renders for a scored recall-null matrix (not dropped)" || no "scored recall-null matrix suppressed the section"
grep -qF "**Latest catch-rate (recall):** n/a" "$h4d" 2>/dev/null && ok "latest recall shown as n/a (tp+fn=0)" || no "recall-null not rendered as n/a"
grep -qF "**Coverage:** 60%" "$h4d" 2>/dev/null && ok "latest coverage 60% still surfaced despite null recall" || no "coverage lost on null-recall run"
grep -qF "33% → n/a" "$h4d" 2>/dev/null && ok "trend shows the n/a point (33% → n/a)" || no "trend dropped/mangled the n/a point"
rm -rf "$(dirname "$H4")"

echo "== 10b. Heal-signal STALE readout (AC7): old or foreign newest row ⇒ stale + age + repos + refresh, no numbers =="
# hs_build <repo> <newest-row-json> — one scored older row (own repo, fresh) + the given newest row,
# then build. Every case below carries a scored matrix, so only the staleness rule can withhold it.
hs_build() {
  mkdir -p "$1/.supervisor/logs" "$1/.supervisor/heal-signal"
  printf '%s\n' '{"ts":"2026-10-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$1/.supervisor/logs/h-a.jsonl"
  { printf '{"schema_version":1,"recorded_at":"%s","repos":["%s"],"n":7,"tp":1,"fp":1,"fn":2,"tn":3,"recall_pct":33,"coverage_pct":50,"self_heal_share_pct":40}\n' "$(days_ago 20)" "$(basename "$1")"
    printf '%s\n' "$2"; } > "$1/.supervisor/heal-signal/results.jsonl"
  ( cd "$1" && bash "$BUILD" >/dev/null 2>&1 )
}
hs_sec() { awk '/^## Heal-signal catch-rate/{f=1;print;next} f&&/^## /{exit} f' "$1/.supervisor/insights/dashboard.md" 2>/dev/null; }
# (a) a 15-day-old newest row naming this checkout ⇒ stale on age alone.
SA="$(mkrepo_named x)"
hs_build "$SA" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":["x"],"n":9,"tp":2,"fn":1,"recall_pct":66,"coverage_pct":70}' "$(days_ago 15)")"
sa="$(hs_sec "$SA")"
grep -qF -- "- **stale** — newest row is 15 day(s) old (limit 14) and names: x (this project: x)" <<<"$sa" && ok "AC7: a 15-day-old ledger says stale with its age, repos and this project's (deduplicated) names" || no "AC7: 15-day-old ledger not marked stale: $sa"
grep -qF -- "- **Refresh:** \`bash \"$HERE/measure-heal-signal.sh\"\`" <<<"$sa" && ok "AC7: stale readout prints the refresh command resolved from the script dir" || no "AC7: refresh command missing/unresolved: $(grep -F Refresh <<<"$sa")"
if grep -qE "Latest catch-rate|66%|Coverage:" <<<"$sa"; then no "AC7: numbers rendered for a stale ledger"; else ok "AC7: no numbers rendered for a stale ledger"; fi
rm -rf "$(dirname "$SA")"
# (b) a fresh newest row naming a tmp.* fixture repo ⇒ stale (the real 2026-08-14 rows' shape).
SB="$(mkrepo_named x)"
hs_build "$SB" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":["tmp.L5nsgKJnWb"],"n":3,"recall_pct":50}' "$(days_ago 1)")"
sb="$(hs_sec "$SB")"
grep -qF "names: tmp.L5nsgKJnWb" <<<"$sb" && grep -qF -- "- **stale**" <<<"$sb" && ok "AC7: a fresh row naming a tmp.* repo is stale" || no "AC7: tmp.* row not marked stale: $sb"
if grep -qF "Latest catch-rate" <<<"$sb"; then no "AC7: numbers rendered for a tmp.* row"; else ok "AC7: no numbers for a tmp.* row"; fi
rm -rf "$(dirname "$SB")"
# (c) a fresh row that ALSO names a repo matching neither this checkout, its main checkout nor origin.
SC2="$(mkrepo_named x)"
hs_build "$SC2" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":["x","someone-else"],"n":3,"recall_pct":50}' "$(days_ago 1)")"
grep -qF -- "- **stale**" <<<"$(hs_sec "$SC2")" && ok "AC7: a row naming a foreign repo (someone-else) is stale" || no "AC7: foreign repo row not marked stale"
rm -rf "$(dirname "$SC2")"
# (d) an unparseable recorded_at cannot be dated ⇒ stale, age unknown (never shown as current).
SD="$(mkrepo_named x)"
hs_build "$SD" '{"schema_version":1,"recorded_at":"not-a-date","repos":["x"],"n":3,"recall_pct":50}'
grep -qF "newest row is unknown day(s) old" <<<"$(hs_sec "$SD")" && ok "AC7: an undatable newest row is stale with age unknown" || no "AC7: undatable row not stale: $(hs_sec "$SD")"
rm -rf "$(dirname "$SD")"
# (d2) a fresh newest row naming NO repo cannot be attributed to this project ⇒ stale.
SE="$(mkrepo_named x)"
hs_build "$SE" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":[],"n":3,"recall_pct":50}' "$(days_ago 1)")"
grep -qF "and names: (none)" <<<"$(hs_sec "$SE")" && ok "AC7: a newest row with an empty repos list is stale (names: (none))" || no "AC7: empty-repos row not stale: $(hs_sec "$SE")"
rm -rf "$(dirname "$SE")"
# (e) a WORKTREE reading rows its main checkout wrote is NOT foreign (main checkout basename).
WM="$(mkrepo_named proj-main)"; WW="$(dirname "$WM")/proj-wt"
( cd "$WM" && git worktree add -q "$WW" -b wt-branch ) >/dev/null 2>&1
hs_build "$WW" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":["proj-main"],"n":5,"tp":1,"fn":1,"recall_pct":50,"coverage_pct":60}' "$(days_ago 1)")"
we="$(hs_sec "$WW")"
grep -qF "**Latest catch-rate (recall):** 50%" <<<"$we" && ok "AC7: a worktree's row naming its main checkout renders numbers (not foreign)" || no "AC7: worktree row wrongly stale: $we"
if grep -qF -- "- **stale**" <<<"$we"; then no "AC7: worktree marked stale"; else ok "AC7: worktree not marked stale"; fi
rm -rf "$(dirname "$WM")"
# (f) a LANE CLONE (own basename L9) reading rows that name its origin repo is NOT foreign.
LC="$(mkrepo_named L9)"; ( cd "$LC" && git remote add origin git@github.com:o/myrepo.git ) >/dev/null 2>&1
hs_build "$LC" "$(printf '{"schema_version":1,"recorded_at":"%s","repos":["myrepo","L9"],"n":5,"tp":1,"fn":1,"recall_pct":50,"coverage_pct":60}' "$(days_ago 1)")"
lc="$(hs_sec "$LC")"
grep -qF "**Latest catch-rate (recall):** 50%" <<<"$lc" && ok "AC7: a lane clone's row naming its origin repo renders numbers (not foreign)" || no "AC7: lane-clone row wrongly stale: $lc"
rm -rf "$(dirname "$LC")"

echo "== 10c. Feature scorecard (AC3): every --json feature id + verdict on one row, nothing extra =="
fs_sec() { awk '/^## Feature scorecard$/{f=1;next} f&&/^## /{exit} f' "$1/.supervisor/insights/dashboard.md" 2>/dev/null; }
FS="$(mkrepo_named fsproj)"
mkdir -p "$FS/.supervisor/logs" "$FS/.supervisor/automate"
printf '%s\n' '{"ts":"2026-10-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$FS/.supervisor/logs/fs-a.jsonl"
# The real sidecar shape (a `SUPERVISOR_RESULT:` block, 2-space keys; risk_classification nests high_risk).
printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  risk_classification:\n    high_risk: true\n    reasons: ["size: changed_files 37 > 15"]\n' > "$FS/.supervisor/automate/2026-10-19-100000.supervisor-result.md"
out="$( cd "$FS" && bash "$BUILD" 2>&1 )"; rc=$?
[ "$rc" -eq 0 ] && ok "AC3: build exits 0 with the scorecard section" || no "AC3: build rc=$rc"
grep -q "^## Feature scorecard$" "$FS/.supervisor/insights/dashboard.md" 2>/dev/null && ok "AC3: Feature scorecard section present" || no "AC3: Feature scorecard section missing"
fsj="$(bash "$HERE/build-feature-scorecard.sh" --json --state-dir "$FS/.supervisor" 2>/dev/null)"
want="$(printf '%s' "$fsj" | jq -r '.features[] | "\(.id)\t\(.verdict)"' 2>/dev/null | sort)"
got="$(fs_sec "$FS" | awk -F' [|] ' '/^\| / && !/^\| Feature \|/ && !/^\|---/ { id=$1; sub(/^\| /,"",id); v=$NF; sub(/ \|$/,"",v); print id "\t" v }' | sort)"
[ -n "$want" ] && ok "AC3: the builder's --json lists features (fixture is not vacuous)" || no "AC3: builder --json empty: $fsj"
[ -n "$want" ] && [ "$want" = "$got" ] && ok "AC3: dashboard rows == --json (id, verdict) set — every feature once, none extra" || no "AC3: rows differ from --json — want: $(printf '%s' "$want" | tr '\t\n' ':;') got: $(printf '%s' "$got" | tr '\t\n' ':;')"
grep -qE '^\| risk_classification \| true \| 1 \| 1 \|' <<<"$(fs_sec "$FS")" && ok "AC3: a fixture record's numbers reach its row (risk_classification ran 1)" || no "AC3: risk_classification row lacks the fixture's numbers: $(grep -F risk_classification <<<"$(fs_sec "$FS")")"
nem="$(printf '%s' "$fsj" | jq -r '.needs_emitter | join(", ")' 2>/dev/null)"
grep -qF -- "- **Needs an emitter:** ${nem:-none}" <<<"$(fs_sec "$FS")" && ok "AC3: needs-an-emitter list rendered from --json" || no "AC3: needs-an-emitter line wrong"
if grep -q "unavailable" <<<"$(fs_sec "$FS")"; then no "AC3: a healthy scorecard rendered as unavailable"; else ok "AC3: a healthy scorecard is not rendered as unavailable"; fi
rm -rf "$(dirname "$FS")"

echo "== 10d. Feature scorecard unavailable (AC10): missing / invalid / empty registry, absent or garbage builder =="
# fs_layout <dir> — a plugin-shaped copy (<dir>/scripts/{build-insights,build-feature-scorecard}.sh)
# with NO docs/feature-scorecard.json, so the REAL builder's default registry is missing.
fs_layout() { mkdir -p "$1/scripts"; cp "$BUILD" "$1/scripts/build-insights.sh"; cp "$HERE/build-feature-scorecard.sh" "$1/scripts/"; }
fs_unavail() {  # fs_unavail <label> <plugin dir> <expected reason fragment>
  local r rc sec; r="$(mkrepo_named fsu)"; mkdir -p "$r/.supervisor/logs"
  printf '%s\n' '{"ts":"2026-10-19T10:00:00Z","event":"session_end","status":"completed"}' > "$r/.supervisor/logs/u.jsonl"
  ( cd "$r" && bash "$2/scripts/build-insights.sh" >/dev/null 2>&1 ); rc=$?
  sec="$(fs_sec "$r")"
  [ "$rc" -eq 0 ] && ok "AC10/$1: build exits 0" || no "AC10/$1: build rc=$rc"
  grep -q "^## Feature scorecard$" "$r/.supervisor/insights/dashboard.md" 2>/dev/null && ok "AC10/$1: heading still rendered" || no "AC10/$1: heading missing"
  grep -q "^Feature scorecard unavailable — .*$3" <<<"$sec" && ok "AC10/$1: section says unavailable ($3)" || no "AC10/$1: no unavailable line naming '$3': $sec"
  if grep -qE '^\| (Feature|---)' <<<"$sec"; then no "AC10/$1: an (empty) table rendered — reads as all clear"; else ok "AC10/$1: no table rendered"; fi
  grep -q "^## View in Obsidian" "$r/.supervisor/insights/dashboard.md" 2>/dev/null && ok "AC10/$1: dashboard not truncated" || no "AC10/$1: dashboard truncated"
  rm -rf "$(dirname "$r")"
}
P1="$(mktemp -d)"; fs_layout "$P1"
fs_unavail "missing-registry" "$P1" "registry"
P2="$(mktemp -d)"; fs_layout "$P2"; mkdir -p "$P2/docs"; printf '{ not json\n' > "$P2/docs/feature-scorecard.json"
fs_unavail "invalid-registry" "$P2" "registry"
P3="$(mktemp -d)"; fs_layout "$P3"; mkdir -p "$P3/docs"; printf '%s\n' '{"schema_version":1,"min_sample":5,"not_features":[],"features":[]}' > "$P3/docs/feature-scorecard.json"
fs_unavail "empty-registry" "$P3" "no features"
P4="$(mktemp -d)"; mkdir -p "$P4/scripts"; cp "$BUILD" "$P4/scripts/build-insights.sh"   # NO sibling builder
fs_unavail "builder-absent" "$P4" "builder not found"
P5="$(mktemp -d)"; mkdir -p "$P5/scripts"; cp "$BUILD" "$P5/scripts/build-insights.sh"
printf '#!/usr/bin/env bash\necho "<<< not json >>>"\nexit 3\n' > "$P5/scripts/build-feature-scorecard.sh"
fs_unavail "garbage-builder" "$P5" "unreadable"
rm -rf "$P1" "$P2" "$P3" "$P4" "$P5"

echo "== 11. Missing-drain reconciliation (AC5) — renders + classifies =="
# A done-brief corpus with three heal-signal PRs:
#   pull/72 — HAS a matching dispatch marker         → reconciled (NOT listed)
#   pull/73 — NO marker, durable run-time opt-out evidence in its `## Outcome` block → opted_out
#   pull/74 — NO marker, NO durable evidence (the silent-drop incident)              → unknown_or_opted_out
# Also include pull/7 as a marker to prove `/pull/7` does NOT satisfy `/pull/72` (exact-URL join).
M="$(mktemp -d)"; ( cd "$M" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$M/.supervisor/logs" "$M/.supervisor/jobs/done" "$M/.supervisor/review-dispatch"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$M/.supervisor/logs/sess-m.jsonl"
URL="https://github.com/o/r/pull"
# done-brief for pull/72 (has marker)
cat > "$M/.supervisor/jobs/done/job-72.md" <<EOF
# Job 72
## Outcome
- **Status:** completed
- **PR:** $URL/72 (base: main)
- **heal_decision:** PASS
EOF
# done-brief for pull/73 (no marker, durable opt-out evidence in Outcome)
cat > "$M/.supervisor/jobs/done/job-73.md" <<EOF
# Job 73
## Outcome
- **Status:** completed
- **PR:** $URL/73 (base: main)
- **heal_decision:** PASS
- **Note:** drain dispatch suppressed via --no-auto-review for this run
EOF
# done-brief for pull/74 (no marker, NO durable evidence — silent drop)
cat > "$M/.supervisor/jobs/done/job-74.md" <<EOF
# Job 74
## Outcome
- **Status:** completed
- **PR:** $URL/74 (base: main)
- **heal_decision:** PASS
EOF
# markers: pull/72 (matches job-72) + pull/7 (must NOT match pull/72)
printf '20260618T195030Z\t%s/72\n' "$URL" > "$M/.supervisor/review-dispatch/aaa"
printf '20260618T195031Z\t%s/7\n'  "$URL" > "$M/.supervisor/review-dispatch/bbb"
( cd "$M" && bash "$BUILD" >/dev/null 2>&1 )
md="$M/.supervisor/insights/dashboard.md"
grep -q "^## Missing-drain reconciliation" "$md" 2>/dev/null && ok "missing-drain section renders when a heal-signal PR has no marker" || no "missing-drain section missing"
# pull/72 has a marker → must NOT appear as a missing row.
mdsec="$(sed -n '/^## Missing-drain reconciliation/,/^## /p' "$md" 2>/dev/null)"
grep -qE "\| $URL/72 \|" < <(printf '%s' "$mdsec") && no "pull/72 listed despite having a matching marker" || ok "pull/72 reconciled (has marker, not listed)"
# pull/73 → opted_out (durable run-time evidence present).
grep -qE "\| $URL/73 \| opted_out \|" < <(printf '%s' "$mdsec") && ok "pull/73 classified opted_out (durable run-time evidence)" || no "pull/73 not classified opted_out"
# pull/74 → unknown_or_opted_out (silent drop, no evidence).
grep -qE "\| $URL/74 \| unknown_or_opted_out \|" < <(printf '%s' "$mdsec") && ok "pull/74 classified unknown_or_opted_out (silent drop, no evidence)" || no "pull/74 not classified unknown_or_opted_out"
# exact-URL join: pull/7 marker must NOT reconcile pull/72.
grep -qF "Missing a drain marker:** 2" < <(printf '%s' "$mdsec") && ok "exact-URL join: 2 missing (pull/7 marker did not satisfy pull/72)" || no "missing count wrong (exact-URL join failed)"
# never a blanket accusation.
grep -qiE "\bdropped\b" < <(printf '%s' "$mdsec") && no "section printed a blanket 'dropped' accusation" || ok "no blanket 'dropped' accusation in the section"
grep -q "^## Summary" "$md" 2>/dev/null && ok "dashboard still renders fully with the missing-drain section" || no "dashboard incomplete with missing-drain section"
rm -rf "$M"

echo "== 12. Missing-drain: opted_out NOT inferred from current config.json =="
# A markerless heal-signal PR with NO durable run-time evidence, but config.json says
# auto_review:false RIGHT NOW. The audit must NOT read config.json → still unknown_or_opted_out
# (config is mutable; reading it would mislabel a genuine later drop as a deliberate opt-out).
C="$(mktemp -d)"; ( cd "$C" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$C/.supervisor/logs" "$C/.supervisor/jobs/done" "$C/.supervisor/review-dispatch"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$C/.supervisor/logs/sess-c.jsonl"
printf '%s\n' '{"auto_review": false}' > "$C/.supervisor/config.json"
URL="https://github.com/o/r/pull"
cat > "$C/.supervisor/jobs/done/job-80.md" <<EOF
# Job 80
## Outcome
- **Status:** completed
- **PR:** $URL/80 (base: main)
- **heal_decision:** PASS
EOF
# a marker for a DIFFERENT pr so the corpus is non-empty and the section renders.
printf '20260618T195030Z\t%s/81\n' "$URL" > "$C/.supervisor/review-dispatch/zzz"
( cd "$C" && bash "$BUILD" >/dev/null 2>&1 )
cd2="$C/.supervisor/insights/dashboard.md"
csec="$(sed -n '/^## Missing-drain reconciliation/,/^## /p' "$cd2" 2>/dev/null)"
grep -qE "\| $URL/80 \| unknown_or_opted_out \|" < <(printf '%s' "$csec") && ok "config.json auto_review:false does NOT yield opted_out (not inferred from current config)" || no "opted_out wrongly inferred from current config.json"
rm -rf "$C"

echo "== 13. Missing-drain section suppressed when no corpus =="
# No done-briefs with Outcome PRs AND no markers → section suppressed entirely (no fabricated zeros).
NS="$(mktemp -d)"; ( cd "$NS" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$NS/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$NS/.supervisor/logs/sess-ns.jsonl"
( cd "$NS" && bash "$BUILD" >/dev/null 2>&1 )
nsd="$NS/.supervisor/insights/dashboard.md"
if grep -q "## Missing-drain reconciliation" "$nsd" 2>/dev/null; then no "missing-drain section appeared with no corpus"; else ok "missing-drain section suppressed when no heal-signal/marker corpus exists"; fi
grep -q "^## Summary" "$nsd" 2>/dev/null && ok "dashboard renders normally with no missing-drain corpus" || no "dashboard broken with no missing-drain corpus"
rm -rf "$NS"

echo "== 14. Missing-drain: prose mention of auto_review/suppress is NOT opted_out (finding #2) =="
# A markerless heal-signal PR whose ## Outcome NARRATES the words "auto_review" and
# "suppress" in prose but records NO durable opt-out FORM (no `--no-auto-review`, no
# `auto_review ... false`). This is exactly the #74-class silent-drop shape — it MUST
# classify unknown_or_opted_out, not opted_out (the old bare-word match mislabeled it,
# hiding the very signal AC5 exists to surface). pull/77 (durable `auto_review == false`)
# must STILL classify opted_out, proving the tightening didn't over-correct.
P="$(mktemp -d)"; ( cd "$P" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$P/.supervisor/logs" "$P/.supervisor/jobs/done" "$P/.supervisor/review-dispatch"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$P/.supervisor/logs/sess-p.jsonl"
URL="https://github.com/o/r/pull"
cat > "$P/.supervisor/jobs/done/job-76.md" <<EOF
# Job 76
## Outcome
- **Status:** completed
- **PR:** $URL/76 (base: main)
- **heal_decision:** PASS
- **Until-mergeable note:** the agent set auto_review then never re-dispatched; the drain was suppressed and the dispatch was missed (a silent drop to investigate).
EOF
cat > "$P/.supervisor/jobs/done/job-77.md" <<EOF
# Job 77
## Outcome
- **Status:** completed
- **PR:** $URL/77 (base: main)
- **heal_decision:** PASS
- **Note:** dispatch disabled (config .auto_review == false) for this run
EOF
printf '20260618T195030Z\t%s/78\n' "$URL" > "$P/.supervisor/review-dispatch/zzz"   # non-empty corpus
( cd "$P" && bash "$BUILD" >/dev/null 2>&1 )
psec="$(sed -n '/^## Missing-drain reconciliation/,/^## /p' "$P/.supervisor/insights/dashboard.md" 2>/dev/null)"
grep -qE "\| $URL/76 \| unknown_or_opted_out \|" < <(printf '%s' "$psec") && ok "prose mention of auto_review/suppress (no durable form) => unknown_or_opted_out (not mislabeled)" || no "prose mention wrongly classified opted_out (finding #2 regression)"
grep -qE "\| $URL/77 \| opted_out \|" < <(printf '%s' "$psec") && ok "durable 'auto_review == false' still => opted_out (tightening didn't over-correct)" || no "durable opt-out form no longer detected"
rm -rf "$P"

echo "== 14b. Missing-drain: a refusal marker is NOT a dispatched drain =="
# dispatch-pr-review.sh writes `ts=..\turl=..\tregime=trusted_root_refused|trusted_root_unreadable`
# when it refuses a trusted-root PR — no runner ever ran. Such a PR must be listed as refused,
# never reconciled as dispatched and never silently dropped. A `regime=pinned` marker still
# reconciles. pull/92 is refused with NO done-brief — it must still be listed.
R="$(mktemp -d)"; ( cd "$R" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$R/.supervisor/logs" "$R/.supervisor/jobs/done" "$R/.supervisor/review-dispatch"
printf '%s\n' '{"ts":"2026-06-19T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$R/.supervisor/logs/sess-r.jsonl"
URL="https://github.com/o/r/pull"
for n in 90 91; do
  printf '# Job %s\n## Outcome\n- **Status:** completed\n- **PR:** %s/%s (base: main)\n- **heal_decision:** PASS\n' "$n" "$URL" "$n" > "$R/.supervisor/jobs/done/job-$n.md"
done
printf 'ts=20261222T100000Z\turl=%s/90\tregime=trusted_root_refused\n'    "$URL" > "$R/.supervisor/review-dispatch/r90"
printf 'ts=20261222T100001Z\turl=%s/91\tregime=pinned\n'                  "$URL" > "$R/.supervisor/review-dispatch/p91"
printf 'ts=20261222T100002Z\turl=%s/92\tregime=trusted_root_unreadable\n' "$URL" > "$R/.supervisor/review-dispatch/u92"
( cd "$R" && bash "$BUILD" >/dev/null 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && ok "build-insights exits 0 with refusal markers" || no "build-insights exit $rc with refusal markers"
rsec="$(sed -n '/^## Missing-drain reconciliation/,/^## /p' "$R/.supervisor/insights/dashboard.md" 2>/dev/null)"
grep -qE "\| $URL/90 \| refused \(trusted_root_refused\) \| job-90\.md \|" < <(printf '%s' "$rsec") && ok "refusal marker => PR listed as refused (not counted as dispatched)" || no "refused PR not listed as refused"
grep -qE "\| $URL/92 \| refused \(trusted_root_unreadable\) \| — \|" < <(printf '%s' "$rsec") && ok "refusal marker with no done-brief still listed (never silently dropped)" || no "refused PR without a done-brief dropped"
grep -qE "\| $URL/91 \|" < <(printf '%s' "$rsec") && no "regime=pinned marker not counted as dispatched" || ok "regime=pinned marker still counts as dispatched"
grep -qF "Refused (no runner ran):** 2" < <(printf '%s' "$rsec") && ok "refused count = 2" || no "refused count wrong"
grep -qF "Dispatch markers:** 1" < <(printf '%s' "$rsec") && ok "dispatched-marker count excludes refusal markers" || no "dispatched-marker count includes refusal markers"
# Mutation control: rewrite pull/90's marker to regime=pinned — it must now reconcile (proves the
# regime field, not the marker's mere presence or name, drives the classification).
printf 'ts=20261222T100000Z\turl=%s/90\tregime=pinned\n' "$URL" > "$R/.supervisor/review-dispatch/r90"
( cd "$R" && bash "$BUILD" >/dev/null 2>&1 )
rsec2="$(sed -n '/^## Missing-drain reconciliation/,/^## /p' "$R/.supervisor/insights/dashboard.md" 2>/dev/null)"
grep -qE "\| $URL/90 \|" < <(printf '%s' "$rsec2") && no "mutation control: pinned pull/90 still listed" || ok "mutation control: same marker with regime=pinned reconciles pull/90"
rm -rf "$R"

echo "== 15. Corpus health — renders with correct counts (both corpora present) =="
# Churn ledger fixture: 2 data lines (one with a hard-coded stale 2020 ts) + 2 curation records
# BOTH targeting the same data entry (curated must count DISTINCT target_key values → 1).
# Lessons fixture: 2 lesson lines (one fresh trailer computed at runtime so the fixture never ages,
# one hard-coded stale 2020 trailer) + a provenance file with 1 add + 1 retract.
CH="$(mktemp -d)"; ( cd "$CH" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CH/.supervisor/logs" "$CH/.supervisor/postmortem" "$CH/.supervisor/memory"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CH/.supervisor/logs/sess-ch.jsonl"
{
  printf '{"ts":"%s","pr_url":"https://github.com/o/r/pull/1","changed_paths":["a"],"review_rounds":2}\n' "$FRESH_TS"
  printf '%s\n' '{"ts":"2020-01-01T00:00:00Z","pr_url":"https://github.com/o/r/pull/2","changed_paths":["b"],"review_rounds":1}'
  printf '%s\n' '{"schema_version":1,"source":"curation","curation_action":"retract","target_key":"https://github.com/o/r/pull/2","replacement":null,"reason":"noise","ts":"2026-06-02T00:00:00Z"}'
  printf '%s\n' '{"schema_version":1,"source":"curation","curation_action":"supersede","target_key":"https://github.com/o/r/pull/2","replacement":"https://github.com/o/r/pull/5","reason":"replaced by a later PR","ts":"2026-06-03T00:00:00Z"}'
} > "$CH/.supervisor/postmortem/results.jsonl"
fresh_iso="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
{
  printf '%s\n' "# Lessons"
  printf '%s\n' "## testing"
  printf '%s\n' "- [testing] run scripts via bash, never inline zsh <!-- last_verified=$fresh_iso -->"
  printf '%s\n' "- [process] an old lesson nobody re-verified <!-- last_verified=2020-01-01T00:00:00Z -->"
} > "$CH/.supervisor/memory/LESSONS.md"
{
  printf '%s\n' '{"action":"add","category":"testing","content_hash":"aaa","prev_hash":"GENESIS"}'
  printf '%s\n' '{"action":"retract","target_key":"testing run scripts via bash, never inline zsh","prev_hash":"bbb"}'
} > "$CH/.supervisor/memory/.lessons-provenance.jsonl"
out="$( cd "$CH" && bash "$BUILD" 2>&1 )"; rc=$?
chd="$CH/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (corpus health present case)" || no "build rc != 0 (corpus health present, rc=$rc)"
grep -q "^## Corpus health" "$chd" 2>/dev/null && ok "corpus health section rendered" || no "corpus health section missing"
grep -qF -- "- churn ledger: 2 entries, 1 curation targets (retracted/superseded), 1 stale (>180d)" "$chd" 2>/dev/null && ok "churn line correct (2 entries, 1 DISTINCT curated across 2 records, 1 stale)" || no "churn line wrong"
grep -qF -- "- lessons: 2 entries, 1 retracted, 1 stale (>90d)" "$chd" 2>/dev/null && ok "lessons line correct (2 entries, 1 retracted, 1 stale)" || no "lessons line wrong"
# Additive: existing sections must be untouched, and the section sits before the Obsidian footer.
grep -q "^## Summary" "$chd" 2>/dev/null && grep -q "^## Recent sessions" "$chd" 2>/dev/null && grep -q "^## View in Obsidian" "$chd" 2>/dev/null && ok "dashboard still renders fully with corpus health" || no "dashboard incomplete with corpus health"
chorder="$(grep -n "^## Corpus health\|^## View in Obsidian" "$chd" 2>/dev/null | head -1)"
grep -q "Corpus health" < <(printf '%s' "$chorder") && ok "corpus health placed before the Obsidian footer" || no "corpus health placed after the footer"
rm -rf "$CH"

echo "== 16. Corpus health — absent corpora degrade gracefully =="
# (a) neither corpus exists → single "(no corpora found)" note, exit 0.
CA="$(mktemp -d)"; ( cd "$CA" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CA/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CA/.supervisor/logs/sess-ca.jsonl"
out="$( cd "$CA" && bash "$BUILD" 2>&1 )"; rc=$?
cad="$CA/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (both corpora absent)" || no "build rc != 0 (both absent, rc=$rc)"
grep -q "^## Corpus health" "$cad" 2>/dev/null && ok "corpus health heading present when corpora absent" || no "corpus health heading missing (absent case)"
grep -qF "(no corpora found)" "$cad" 2>/dev/null && ok "no-corpora note rendered" || no "no-corpora note missing"
grep -q "^## Summary" "$cad" 2>/dev/null && grep -q "^## Cost" "$cad" 2>/dev/null && ok "dashboard still renders fully (corpora absent)" || no "dashboard incomplete (corpora absent)"
rm -rf "$CA"
# (b) ledger present, lessons absent → churn counts + per-corpus "absent" note.
CB="$(mktemp -d)"; ( cd "$CB" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CB/.supervisor/logs" "$CB/.supervisor/postmortem"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CB/.supervisor/logs/sess-cb.jsonl"
printf '{"ts":"%s","pr_url":"https://github.com/o/r/pull/9","changed_paths":["c"]}\n' "$FRESH_TS" > "$CB/.supervisor/postmortem/results.jsonl"
( cd "$CB" && bash "$BUILD" >/dev/null 2>&1 )
cbd="$CB/.supervisor/insights/dashboard.md"
grep -qF -- "- churn ledger: 1 entries, 0 curation targets (retracted/superseded), 0 stale (>180d)" "$cbd" 2>/dev/null && ok "churn line renders alone (1 entry, zeros)" || no "churn-only line wrong"
grep -qF -- "- lessons: absent" "$cbd" 2>/dev/null && ok "lessons absent note rendered" || no "lessons absent note missing"
rm -rf "$CB"

echo "== 17. Corpus health — malformed JSONL lines skipped, presence discipline honored =="
# Ledger: 1 good data line + 2 malformed lines + a valid-JSON non-object scalar line (`42` —
# must NOT count as a data entry; object-only insulation) + curation records with explicit-null and MISSING
# target_key (jq has() presence discipline — neither may count as curated). Provenance: 1 retract
# + 1 malformed line. Nothing crashes; remaining counts stay correct.
CM="$(mktemp -d)"; ( cd "$CM" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CM/.supervisor/logs" "$CM/.supervisor/postmortem" "$CM/.supervisor/memory"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CM/.supervisor/logs/sess-cm.jsonl"
{
  printf '{"ts":"%s","pr_url":"https://github.com/o/r/pull/3","changed_paths":["a"]}\n' "$FRESH_TS"
  printf '%s\n' '{not json at all'
  printf '%s\n' '42'
  printf '%s\n' '{"source":"curation","curation_action":"retract"'
  printf '%s\n' '{"schema_version":1,"source":"curation","curation_action":"retract","target_key":null,"replacement":null,"reason":"explicit null key","ts":"2026-06-02T00:00:00Z"}'
  printf '%s\n' '{"schema_version":1,"source":"curation","curation_action":"retract","replacement":null,"reason":"missing key","ts":"2026-06-02T00:00:00Z"}'
} > "$CM/.supervisor/postmortem/results.jsonl"
{
  printf '%s\n' "# Lessons"
  printf '%s\n' "## testing"
  printf '%s\n' "- [testing] a lesson with no trailer at all"
} > "$CM/.supervisor/memory/LESSONS.md"
{
  printf '%s\n' '{"action":"retract","target_key":"testing a lesson","prev_hash":"aaa"}'
  printf '%s\n' 'garbage not json'
} > "$CM/.supervisor/memory/.lessons-provenance.jsonl"
out="$( cd "$CM" && bash "$BUILD" 2>&1 )"; rc=$?
cmd2="$CM/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 despite malformed JSONL in both corpora" || no "build rc != 0 (malformed case, rc=$rc)"
grep -qF -- "- churn ledger: 1 entries, 0 curation targets (retracted/superseded), 0 stale (>180d)" "$cmd2" 2>/dev/null && ok "malformed + bare-scalar + null/missing target_key skipped (1 entry, 0 curated)" || no "malformed-ledger counts wrong"
grep -qF -- "- lessons: 1 entries, 1 retracted, 0 stale (>90d)" "$cmd2" 2>/dev/null && ok "lessons: malformed provenance skipped, trailerless lesson counts fresh" || no "malformed-lessons counts wrong"
rm -rf "$CM"

echo "== 18. Corpus health — CHURN_STALE_DAYS override changes the stale count =="
# Same fixture 3× — default (2020 ts stale at >180d), a huge override (nothing stale, and the
# suffix reflects the override), and a NON-NUMERIC override (must fall back to 180).
CO="$(mktemp -d)"; ( cd "$CO" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CO/.supervisor/logs" "$CO/.supervisor/postmortem"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CO/.supervisor/logs/sess-co.jsonl"
{
  printf '{"ts":"%s","pr_url":"https://github.com/o/r/pull/4","changed_paths":["a"]}\n' "$FRESH_TS"
  printf '%s\n' '{"ts":"2020-01-01T00:00:00Z","pr_url":"https://github.com/o/r/pull/5","changed_paths":["b"]}'
} > "$CO/.supervisor/postmortem/results.jsonl"
cod="$CO/.supervisor/insights/dashboard.md"
( cd "$CO" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- churn ledger: 2 entries, 0 curation targets (retracted/superseded), 1 stale (>180d)" "$cod" 2>/dev/null && ok "default threshold: 1 stale (>180d)" || no "default-threshold stale count wrong"
( cd "$CO" && CHURN_STALE_DAYS=100000 bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- churn ledger: 2 entries, 0 curation targets (retracted/superseded), 0 stale (>100000d)" "$cod" 2>/dev/null && ok "CHURN_STALE_DAYS=100000: 0 stale and suffix reflects override" || no "override stale count/suffix wrong"
( cd "$CO" && CHURN_STALE_DAYS=abc bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- churn ledger: 2 entries, 0 curation targets (retracted/superseded), 1 stale (>180d)" "$cod" 2>/dev/null && ok "non-numeric CHURN_STALE_DAYS falls back to 180" || no "non-numeric override did not fall back to 180"
rm -rf "$CO"

echo "== 19. Token economics — proxy ledger lines → section + proxy label =="
# session_end (required for a dashboard) + two token_ledger proxy lines across roles.
TP="$(mktemp -d)"; ( cd "$TP" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$TP/.supervisor/logs"
{
  printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-tp","ts":"2026-06-01T10:01:00Z","agent_type":"loomwright:code-reviewer","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":1000}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-tp","ts":"2026-06-01T10:02:00Z","agent_type":"loomwright:supervisor-runner","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":2500}'
} > "$TP/.supervisor/logs/sess-tp.jsonl"
out="$( cd "$TP" && bash "$BUILD" 2>&1 )"; rc=$?
tpd="$TP/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (token economics proxy case)" || no "build rc != 0 (proxy case, rc=$rc)"
grep -q "^## Token economics" "$tpd" 2>/dev/null && ok "Token economics section rendered (proxy fixture)" || no "Token economics section missing (proxy)"
grep -qiE "proxy" "$tpd" 2>/dev/null && ok "section labels proxy path" || no "proxy label missing"
grep -qF "transcript_bytes" "$tpd" 2>/dev/null && ok "proxy kind transcript_bytes surfaced" || no "transcript_bytes kind missing"
grep -qF "| loomwright:code-reviewer | 1 | 1000 |" "$tpd" 2>/dev/null && ok "proxy per-role row for code-reviewer (1000 bytes)" || no "code-reviewer proxy row wrong"
grep -qF "**Total transcript bytes:** 3500" "$tpd" 2>/dev/null && ok "proxy total transcript bytes = 3500" || no "proxy byte total wrong"
# Cost stub still present and distinct from Token economics.
grep -q "ccusage" "$tpd" 2>/dev/null && ok "Cost/ccusage stub still present alongside Token economics" || no "Cost stub lost"
# Placement: Cost → Token economics → Recent sessions
te_order="$(awk '/^## Cost$/{c=NR} /^## Token economics$/{t=NR} /^## Recent sessions$/{r=NR} END{print c+0,t+0,r+0}' "$tpd")"
set -- $te_order
[ "$1" -gt 0 ] && [ "$2" -gt "$1" ] && [ "$3" -gt "$2" ] && ok "Token economics placed after Cost and before Recent sessions" || no "Token economics placement wrong (Cost=$1 TE=$2 Recent=$3)"
rm -rf "$TP"

echo "== 20. Token economics — real usage (proxy:false) → non-proxy path =="
TR="$(mktemp -d)"; ( cd "$TR" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$TR/.supervisor/logs"
{
  printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-tr","ts":"2026-06-01T10:01:00Z","agent_type":"loomwright:supervisor-runner","proxy":false,"usage":{"input_tokens":1200,"output_tokens":340,"cache_read_input_tokens":50,"cache_creation_input_tokens":10}}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-tr","ts":"2026-06-01T10:02:00Z","agent_type":"loomwright:code-reviewer","proxy":false,"input_tokens":800,"output_tokens":100}'
} > "$TR/.supervisor/logs/sess-tr.jsonl"
( cd "$TR" && bash "$BUILD" >/dev/null 2>&1 )
trd="$TR/.supervisor/insights/dashboard.md"
grep -q "^## Token economics" "$trd" 2>/dev/null && ok "Token economics section rendered (real-usage fixture)" || no "Token economics section missing (real)"
grep -qF "**Real usage (\`proxy: false\`):** 2" "$trd" 2>/dev/null && ok "real-usage event count = 2" || no "real-usage count wrong"
grep -qF "**Real usage (per role)**" "$trd" 2>/dev/null && ok "real-usage per-role heading present (non-proxy path)" || no "real-usage heading missing"
grep -qF "| loomwright:supervisor-runner | 1 | 1200 | 340 |" "$trd" 2>/dev/null && ok "supervisor-runner real totals (1200/340)" || no "supervisor-runner real row wrong"
grep -qF "| loomwright:code-reviewer | 1 | 800 | 100 |" "$trd" 2>/dev/null && ok "code-reviewer real totals (800/100)" || no "code-reviewer real row wrong"
# Nested usage carries cache fields → cache-hit ratio MUST appear; top-level-only row has none but section still shows ratio from the nested one.
grep -qF "cache_read share of (cache_read+cache_creation+input)" "$trd" 2>/dev/null && ok "cache_read share shown when cache fields exist" || no "cache_read share missing despite cache fields"
# Must NOT claim the real path is a proxy / transcript_bytes table for these events.
tesec="$(sed -n '/^## Token economics/,/^## Recent sessions/p' "$trd" 2>/dev/null)"
grep -qF "Transcript-byte proxy" < <(printf '%s' "$tesec") && no "proxy subsection appeared with only real-usage lines" || ok "no proxy subsection on real-only corpus"
rm -rf "$TR"

echo "== 21. Token economics — absent ledger → degrade note =="
TA="$(mktemp -d)"; ( cd "$TA" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$TA/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$TA/.supervisor/logs/sess-ta.jsonl"
out="$( cd "$TA" && bash "$BUILD" 2>&1 )"; rc=$?
tad="$TA/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (token economics absent)" || no "build rc != 0 (absent TE, rc=$rc)"
grep -q "^## Token economics" "$tad" 2>/dev/null && ok "Token economics heading present when ledger absent" || no "Token economics heading missing (absent)"
grep -qF "No \`token_ledger\` events recorded yet" "$tad" 2>/dev/null && ok "absent-ledger degrade note rendered" || no "absent-ledger degrade note missing"
grep -q "^## Summary" "$tad" 2>/dev/null && grep -q "^## Cost" "$tad" 2>/dev/null && ok "dashboard still renders fully (token ledger absent)" || no "dashboard incomplete (token ledger absent)"
rm -rf "$TA"

echo "== 22. Token economics — malformed JSONL line skipped =="
# One good proxy line + garbage lines; counts must reflect only the good line; exit 0.
TM="$(mktemp -d)"; ( cd "$TM" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$TM/.supervisor/logs"
{
  printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}'
  printf '%s\n' '{not valid json'
  printf '%s\n' '42'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-tm","agent_type":"loomwright:product-owner","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":42}'
  printf '%s\n' '{"event":"token_ledger"'
} > "$TM/.supervisor/logs/sess-tm.jsonl"
out="$( cd "$TM" && bash "$BUILD" 2>&1 )"; rc=$?
tmd="$TM/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 despite malformed token_ledger JSONL" || no "build rc != 0 (malformed TE, rc=$rc)"
grep -qF "**Proxy (\`proxy: true\`):** 1" "$tmd" 2>/dev/null && ok "malformed lines skipped (1 proxy event counted)" || no "malformed skip counts wrong"
grep -qF "| loomwright:product-owner | 1 | 42 |" "$tmd" 2>/dev/null && ok "only the good proxy line aggregated" || no "good proxy line lost among malformed"
rm -rf "$TM"

echo "== 23. Loop evidence — data path (runs + era bucket, strict clean counting) =="
# Three runs, all plugin_version 15.12.0 (→ one post_orientation_memos era bucket):
#   le-a: PR 1, postmortem review_rounds=0, heal_iterations=1 → clean == "yes"
#   le-b: PR 2, postmortem review_rounds=2, heal_iterations=3 → clean == "no (…)"
#   le-c: PR 3, NO postmortem entry, heal_iterations=1 → clean == "insufficient_data(no_postmortem)"
# → headline MUST read "1 of 3 ... (1 of 2 measured runs — runs with review data; ...)":
#   strict clean=="yes" counting over the ALL-runs denominator, with the measured subset
#   (clean != insufficient_data*) parenthetical — le-c is unmeasured, so measured (2) < total (3)
#   proves the measured count is derived from clean labels, not just echoing the total.
# No PR is in the temp repo's git history → landed 0/3, durable 0/3 in the era row.
LE="$(mktemp -d)"; ( cd "$LE" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$LE/.supervisor/logs" "$LE/.supervisor/postmortem"
printf '%s\n' '{"ts":"2026-07-20T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"plugin_version":"15.12.0","pr_url":"https://github.com/o/r/pull/1"}' > "$LE/.supervisor/logs/le-a.jsonl"
printf '%s\n' '{"ts":"2026-07-20T11:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":3,"plugin_version":"15.12.0","pr_url":"https://github.com/o/r/pull/2"}' > "$LE/.supervisor/logs/le-b.jsonl"
printf '%s\n' '{"ts":"2026-07-20T12:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"plugin_version":"15.12.0","pr_url":"https://github.com/o/r/pull/3"}' > "$LE/.supervisor/logs/le-c.jsonl"
{
  printf '%s\n' '{"ts":"2026-07-20T12:00:00Z","repo":"o/r","number":1,"pr_url":"https://github.com/o/r/pull/1","changed_paths":["a"],"review_rounds":0}'
  printf '%s\n' '{"ts":"2026-07-20T12:00:00Z","repo":"o/r","number":2,"pr_url":"https://github.com/o/r/pull/2","changed_paths":["b"],"review_rounds":2}'
} > "$LE/.supervisor/postmortem/results.jsonl"
out="$( cd "$LE" && bash "$BUILD" 2>&1 )"; rc=$?
led="$LE/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (loop evidence data path)" || no "build rc != 0 (loop evidence data path, rc=$rc)"
grep -q "^## Loop evidence (unattended-quality funnel)" "$led" 2>/dev/null && ok "loop evidence section rendered" || no "loop evidence section missing"
grep -qF -- "- **Funnel headline:** 1 of 3 finished runs verifiably clean (1 of 2 measured runs — runs with review data; clean = yes, unverifiable runs count as not clean)" "$led" 2>/dev/null && ok "headline exact: strict clean==yes over all runs + measured subset (le-c unmeasured, le-b counts against)" || no "funnel headline wrong (strict clean counting or measured denominator broken)"
grep -qF "| post_orientation_memos | 3 | 0/3 | 1/2 | no data | 1.7 (3 runs) | 1.0 (2 runs) | 0 |" "$led" 2>/dev/null && ok "era-buckets row correct (3 runs, 1 clean of the 2 measured, durable not known, each average with its runs)" || no "era-buckets row wrong"
grep -qF "Full per-run funnel table (deliberately NOT inlined" "$led" 2>/dev/null && ok "pointer line to the full per-run table present" || no "pointer line missing"
if grep -qF "| run | version | landed | clean | durable | cheap |" "$led" 2>/dev/null; then no "full per-run funnel table leaked into the dashboard"; else ok "per-run funnel table NOT inlined (dashboard stays skimmable)"; fi
grep -q "^## Summary" "$led" 2>/dev/null && grep -q "^## Recent sessions" "$led" 2>/dev/null && ok "dashboard still renders fully with the loop evidence section" || no "dashboard incomplete with loop evidence section"
rm -rf "$LE"

echo "== 24. Loop evidence — builder present but no usable records → no-data note =="
# A copied build-insights.sh whose SIBLING builder exists but emits only a data_quality
# record (zero type=="run" lines) → le_total=0 → one-line no-data note; build still exits 0.
LN="$(mktemp -d)"; ( cd "$LN" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$LN/.supervisor/logs"
printf '%s\n' '{"ts":"2026-07-20T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$LN/.supervisor/logs/sess-ln.jsonl"
SDN="$(mktemp -d)"
cp "$BUILD" "$SDN/build-insights.sh"
cat > "$SDN/build-loop-evidence.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '{"type":"data_quality","notes":["no runs observable"]}'
exit 0
EOF
out="$( cd "$LN" && bash "$SDN/build-insights.sh" 2>&1 )"; rc=$?
lnd="$LN/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (builder emits no run records)" || no "build rc != 0 (no-usable-records case, rc=$rc)"
grep -q "^## Loop evidence (unattended-quality funnel)" "$lnd" 2>/dev/null && ok "loop evidence heading still rendered (always-rendered convention)" || no "loop evidence heading missing (no-usable-records)"
grep -qF "_No loop-evidence data yet" "$lnd" 2>/dev/null && ok "one-line no-data note rendered" || no "no-data note missing (no-usable-records)"
if grep -qF "Funnel headline" "$lnd" 2>/dev/null; then no "headline fabricated with zero run records"; else ok "no fabricated headline on zero run records"; fi
grep -q "^## Summary" "$lnd" 2>/dev/null && grep -q "^## View in Obsidian" "$lnd" 2>/dev/null && ok "dashboard still renders fully (no-usable-records)" || no "dashboard incomplete (no-usable-records)"
rm -rf "$LN" "$SDN"

echo "== 25. Loop evidence — builder script absent → note, build succeeds =="
# A copied build-insights.sh with NO sibling build-loop-evidence.sh at all → the [ -f ] guard
# skips the invocation entirely → no-data note; dashboard build still succeeds.
LA="$(mktemp -d)"; ( cd "$LA" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$LA/.supervisor/logs"
printf '%s\n' '{"ts":"2026-07-20T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$LA/.supervisor/logs/sess-la.jsonl"
SDA="$(mktemp -d)"
cp "$BUILD" "$SDA/build-insights.sh"   # deliberately NO sibling build-loop-evidence.sh
out="$( cd "$LA" && bash "$SDA/build-insights.sh" 2>&1 )"; rc=$?
lad="$LA/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 with the builder script absent" || no "build rc != 0 (builder-absent case, rc=$rc)"
grep -q "^## Loop evidence (unattended-quality funnel)" "$lad" 2>/dev/null && grep -qF "_No loop-evidence data yet" "$lad" 2>/dev/null && ok "builder-absent degrades to the no-data note" || no "builder-absent note missing"
grep -q "^## Summary" "$lad" 2>/dev/null && grep -q "^## View in Obsidian" "$lad" 2>/dev/null && ok "dashboard still renders fully (builder absent)" || no "dashboard incomplete (builder absent)"
rm -rf "$LA" "$SDA"

echo "== 26. Loop evidence — builder emits garbage + non-zero exit → note, dashboard survives =="
# A sibling builder that spews non-JSONL garbage AND exits 3 — the guarded `|| true` subshell +
# numeric normalization must degrade to the no-data note without killing the set -u/pipefail build.
LG="$(mktemp -d)"; ( cd "$LG" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$LG/.supervisor/logs"
printf '%s\n' '{"ts":"2026-07-20T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$LG/.supervisor/logs/sess-lg.jsonl"
SDG="$(mktemp -d)"
cp "$BUILD" "$SDG/build-insights.sh"
cat > "$SDG/build-loop-evidence.sh" <<'EOF'
#!/usr/bin/env bash
echo '<<< definitely not JSONL >>>'
echo 'more garbage: {"type": broken'
exit 3
EOF
out="$( cd "$LG" && bash "$SDG/build-insights.sh" 2>&1 )"; rc=$?
lgd="$LG/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 despite garbage-emitting builder with non-zero exit" || no "build rc != 0 (garbage-builder case, rc=$rc)"
grep -q "^## Loop evidence (unattended-quality funnel)" "$lgd" 2>/dev/null && grep -qF "_No loop-evidence data yet" "$lgd" 2>/dev/null && ok "garbage output degrades to the no-data note" || no "garbage-builder note missing"
if grep -qF "definitely not JSONL" "$lgd" 2>/dev/null; then no "builder garbage leaked into the dashboard"; else ok "builder garbage never leaks into the dashboard"; fi
grep -q "^## System Twin growth" "$lgd" 2>/dev/null && grep -q "^## View in Obsidian" "$lgd" 2>/dev/null && ok "sections after loop evidence still render (build not truncated)" || no "dashboard truncated after garbage builder"
rm -rf "$LG" "$SDG"

echo "== 27. Corpus health — rules decay: aged entry flagged, fresh entry not, absent dir noted =="
RD="$(mktemp -d)"; ( cd "$RD" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$RD/.supervisor/logs" "$RD/.agent/rules"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$RD/.supervisor/logs/sess-rd.jsonl"
cat > "$RD/.agent/rules/general.json" <<EOF
[
  {"id":"r-old","category":"general","statement":"old one","enforcement":"advisory","check":null,"provenance":{"source":"x","added":"2020-01-01T00:00:00Z"}},
  {"id":"r-fresh","category":"general","statement":"fresh one","enforcement":"advisory","check":null,"provenance":{"source":"x","added":"$FRESH_TS"}}
]
EOF
( cd "$RD" && bash "$BUILD" >/dev/null 2>&1 )
rdd="$RD/.supervisor/insights/dashboard.md"
grep -qF -- "- rules: 2 entries, 1 decayed (age >180d; flag only, never auto-deleted)" "$rdd" 2>/dev/null && ok "rules: 1 of 2 aged entries flagged decayed (fresh entry untouched)" || no "rules decay count wrong"
# The store on disk must be BYTE-IDENTICAL — flag-only, never auto-delete.
grep -qF '"id":"r-old"' "$RD/.agent/rules/general.json" 2>/dev/null && grep -qF '"id":"r-fresh"' "$RD/.agent/rules/general.json" 2>/dev/null && ok "rules store untouched (flag only, never auto-deleted)" || no "rules store was mutated by a read-only dashboard build"
rm -rf "$RD"

RA="$(mktemp -d)"; ( cd "$RA" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$RA/.supervisor/logs" "$RA/.supervisor/postmortem"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$RA/.supervisor/logs/sess-ra.jsonl"
# Seed the churn ledger so a non-absent sibling corpus keeps the "(no corpora found)" gate from
# firing here — this fixture's intent is "rules dir absent, degrade gracefully", not "everything
# absent" (that all-four-absent case is covered separately by test 16(a) and the HIGH-3 regression
# test below; co-rendering "(no corpora found)" with a populated line is exactly bot-review HIGH-3).
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","source":"other"}' > "$RA/.supervisor/postmortem/results.jsonl"
( cd "$RA" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- rules: absent" "$RA/.supervisor/insights/dashboard.md" 2>/dev/null && ok "rules: absent dir degrades to a note" || no "rules-absent note missing"
rm -rf "$RA"

echo "== 28. Corpus health — orientation decay: unresolvable head_sha + aged written_at, fresh memo not flagged =="
OD="$(mktemp -d)"; ( cd "$OD" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$OD/.supervisor/logs" "$OD/.agent/orientation"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$OD/.supervisor/logs/sess-od.jsonl"
HEAD_SHA="$(cd "$OD" && git rev-parse HEAD)"
{
  printf '%s\n' "<!-- written_at: 2020-01-01T00:00:00Z | head_sha: deadbeefdeadbeefdeadbeefdeadbeefdeadbeef | areas: scripts -->"
  printf '%s\n' "summary of a dangling-basis memo"
  printf '%s\n' "body"
} > "$OD/.agent/orientation/area-dangling.md"
{
  printf '%s\n' "<!-- written_at: 2020-01-01T00:00:00Z | head_sha: ${HEAD_SHA} | areas: scripts -->"
  printf '%s\n' "summary of an aged-but-resolvable memo"
  printf '%s\n' "body"
} > "$OD/.agent/orientation/area-aged.md"
{
  printf '%s\n' "<!-- written_at: $(date -u +%Y-%m-%dT%H:%M:%SZ) | head_sha: ${HEAD_SHA} | areas: scripts -->"
  printf '%s\n' "summary of a fresh, resolvable memo"
  printf '%s\n' "body"
} > "$OD/.agent/orientation/area-fresh.md"
( cd "$OD" && bash "$BUILD" >/dev/null 2>&1 )
odd="$OD/.supervisor/insights/dashboard.md"
grep -qF -- "- orientation: 3 entries, 2 decayed (unresolvable head_sha or age >180d; flag only, never auto-deleted)" "$odd" 2>/dev/null && ok "orientation: dangling-basis + aged memo both decayed, fresh memo is not" || no "orientation decay count wrong"
# The store on disk must be untouched — flag-only, never auto-delete (all 3 memo files still exist).
if [ -f "$OD/.agent/orientation/area-dangling.md" ] && [ -f "$OD/.agent/orientation/area-aged.md" ] && [ -f "$OD/.agent/orientation/area-fresh.md" ]; then
  ok "orientation store untouched (flag only, never auto-deleted)"
else
  no "an orientation memo was deleted by a read-only dashboard build"
fi
rm -rf "$OD"

OA="$(mktemp -d)"; ( cd "$OA" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$OA/.supervisor/logs" "$OA/.supervisor/postmortem"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$OA/.supervisor/logs/sess-oa.jsonl"
# Seed the churn ledger (see the RA fixture comment above) so this stays a "orientation dir
# absent, degrade gracefully" case rather than a redundant all-four-absent case.
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","source":"other"}' > "$OA/.supervisor/postmortem/results.jsonl"
( cd "$OA" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- orientation: absent" "$OA/.supervisor/insights/dashboard.md" 2>/dev/null && ok "orientation: absent dir degrades to a note" || no "orientation-absent note missing"
rm -rf "$OA"

echo "== 29. Corpus health — RULES_STALE_DAYS / ORIENTATION_STALE_DAYS overrides + non-numeric fallback =="
RO="$(mktemp -d)"; ( cd "$RO" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$RO/.supervisor/logs" "$RO/.agent/rules"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$RO/.supervisor/logs/sess-ro.jsonl"
cat > "$RO/.agent/rules/general.json" <<'EOF'
[{"id":"r-old","category":"general","statement":"old one","enforcement":"advisory","check":null,"provenance":{"source":"x","added":"2020-01-01T00:00:00Z"}}]
EOF
rod="$RO/.supervisor/insights/dashboard.md"
( cd "$RO" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- rules: 1 entries, 1 decayed (age >180d; flag only, never auto-deleted)" "$rod" 2>/dev/null && ok "rules default threshold: 1 decayed (>180d)" || no "rules default-threshold decay count wrong"
( cd "$RO" && RULES_STALE_DAYS=100000 bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- rules: 1 entries, 0 decayed (age >100000d; flag only, never auto-deleted)" "$rod" 2>/dev/null && ok "RULES_STALE_DAYS=100000: 0 decayed and suffix reflects override" || no "rules override decay count/suffix wrong"
( cd "$RO" && RULES_STALE_DAYS=abc bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- rules: 1 entries, 1 decayed (age >180d; flag only, never auto-deleted)" "$rod" 2>/dev/null && ok "non-numeric RULES_STALE_DAYS falls back to 180" || no "non-numeric rules override did not fall back to 180"
rm -rf "$RO"

OO="$(mktemp -d)"; ( cd "$OO" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$OO/.supervisor/logs" "$OO/.agent/orientation"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$OO/.supervisor/logs/sess-oo.jsonl"
OO_SHA="$(cd "$OO" && git rev-parse HEAD)"
{
  printf '%s\n' "<!-- written_at: 2020-01-01T00:00:00Z | head_sha: ${OO_SHA} | areas: scripts -->"
  printf '%s\n' "summary of an aged-but-resolvable memo"
  printf '%s\n' "body"
} > "$OO/.agent/orientation/area-aged.md"
ood="$OO/.supervisor/insights/dashboard.md"
( cd "$OO" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- orientation: 1 entries, 1 decayed (unresolvable head_sha or age >180d; flag only, never auto-deleted)" "$ood" 2>/dev/null && ok "orientation default threshold: 1 decayed (>180d, aged written_at)" || no "orientation default-threshold decay count wrong"
( cd "$OO" && ORIENTATION_STALE_DAYS=100000 bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- orientation: 1 entries, 0 decayed (unresolvable head_sha or age >100000d; flag only, never auto-deleted)" "$ood" 2>/dev/null && ok "ORIENTATION_STALE_DAYS=100000: 0 decayed and suffix reflects override" || no "orientation override decay count/suffix wrong"
( cd "$OO" && ORIENTATION_STALE_DAYS=abc bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "- orientation: 1 entries, 1 decayed (unresolvable head_sha or age >180d; flag only, never auto-deleted)" "$ood" 2>/dev/null && ok "non-numeric ORIENTATION_STALE_DAYS falls back to 180" || no "non-numeric orientation override did not fall back to 180"
rm -rf "$OO"

echo "== 30. Whole-stack advisory budget — advisory_total aggregation, target compare, absent degrade =="
AB="$(mktemp -d)"; ( cd "$AB" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$AB/.supervisor/logs"
{
  printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-ab","ts":"2026-06-01T10:01:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":100,"advisory_total":15000,"advisory_total_kind":"context_bytes"}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-ab","ts":"2026-06-01T10:02:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":200,"advisory_total":25000,"advisory_total_kind":"context_bytes"}'
} > "$AB/.supervisor/logs/sess-ab.jsonl"
abd="$AB/.supervisor/insights/dashboard.md"
( cd "$AB" && bash "$BUILD" >/dev/null 2>&1 )
grep -q "^### Whole-stack advisory budget" "$abd" 2>/dev/null && ok "whole-stack advisory budget subsection rendered" || no "whole-stack advisory budget subsection missing"
grep -qF -- "**Events with \`advisory_total\`:** 2  ·  **Latest:** 25000 bytes  ·  **Avg:** 20000 bytes  ·  **Max:** 25000 bytes" "$abd" 2>/dev/null && ok "advisory_total aggregation (count/latest/avg/max) correct" || no "advisory_total aggregation wrong"
grep -qF -- "**Target:** ≤20000 bytes/run" "$abd" 2>/dev/null && grep -qF -- "**Over target:** 1 of 2 event(s)" "$abd" 2>/dev/null && ok "default target 20000 and over-target count (1 of 2) correct" || no "default target/over-target wrong"
( cd "$AB" && ADVISORY_BUDGET_TARGET_BYTES=30000 bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "**Target:** ≤30000 bytes/run" "$abd" 2>/dev/null && grep -qF -- "**Over target:** 0 of 2 event(s)" "$abd" 2>/dev/null && ok "ADVISORY_BUDGET_TARGET_BYTES override changes target + over-target count" || no "target override did not apply"
# Distinctness: the reconciliation note must be present, naming the pre-existing era-bucket
# proxy explicitly, so the dashboard never carries two unexplained advisory-token numbers.
grep -qF "DISTINCT from the **Advisory tokens (compute-spend)** column in the Loop-evidence era-bucket table" "$abd" 2>/dev/null && ok "reconciliation note distinguishes advisory_total from the era-bucket advisory_tokens proxy" || no "reconciliation note missing"
rm -rf "$AB"

AN="$(mktemp -d)"; ( cd "$AN" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$AN/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$AN/.supervisor/logs/sess-an.jsonl"
and="$AN/.supervisor/insights/dashboard.md"
out="$( cd "$AN" && bash "$BUILD" 2>&1 )"; rc=$?
[ "$rc" -eq 0 ] && ok "build exits 0 with no advisory_total events at all" || no "build rc != 0 (no advisory_total events, rc=$rc)"
grep -qF "No \`advisory_total\` events recorded yet" "$and" 2>/dev/null && ok "absent advisory_total degrades to a note" || no "absent advisory_total degrade note missing"
rm -rf "$AN"

echo "== 31. Corpus health — bot-review HIGH-3 regression: '(no corpora found)' never co-renders with a =="
echo "==     populated rules/orientation decay line (seed ONLY rules+orientation; churn+lessons absent) =="
# This is the exact co-render bug: the gate used to fire on churn+lessons ALONE, so a populated
# rules/orientation line could render directly beneath "(no corpora found)". Seed ONLY rules +
# orientation (no .supervisor/postmortem/results.jsonl, no .supervisor/memory/LESSONS.md) and
# assert the two states are mutually exclusive in the rendered dashboard.
CR="$(mktemp -d)"; ( cd "$CR" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$CR/.supervisor/logs" "$CR/.agent/rules" "$CR/.agent/orientation"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$CR/.supervisor/logs/sess-cr.jsonl"
cat > "$CR/.agent/rules/general.json" <<EOF
[
  {"id":"cr-rule","category":"general","statement":"a live rule","enforcement":"advisory","check":null,"provenance":{"source":"x","added":"$FRESH_TS"}}
]
EOF
CR_HEAD_SHA="$(cd "$CR" && git rev-parse HEAD)"
{
  printf '%s\n' "<!-- written_at: $(date -u +%Y-%m-%dT%H:%M:%SZ) | head_sha: ${CR_HEAD_SHA} | areas: scripts -->"
  printf '%s\n' "summary of a live orientation memo"
  printf '%s\n' "body"
} > "$CR/.agent/orientation/area-live.md"
out="$( cd "$CR" && bash "$BUILD" 2>&1 )"; rc=$?
crd="$CR/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (rules+orientation only, churn+lessons absent)" || no "build rc != 0 (rules+orientation only, rc=$rc)"
grep -qF -- "- rules: 1 entries, 0 decayed" "$crd" 2>/dev/null && ok "rules line renders (populated, not decayed)" || no "rules line missing/wrong when only rules+orientation seeded"
grep -qF -- "- orientation: 1 entries, 0 decayed" "$crd" 2>/dev/null && ok "orientation line renders (populated, not decayed)" || no "orientation line missing/wrong when only rules+orientation seeded"
grep -qF -- "- churn ledger: absent" "$crd" 2>/dev/null && ok "churn ledger absent note renders independently" || no "churn ledger absent note missing"
grep -qF -- "- lessons: absent" "$crd" 2>/dev/null && ok "lessons absent note renders independently" || no "lessons absent note missing"
if grep -qF "(no corpora found)" "$crd" 2>/dev/null; then
  no "HIGH-3 REGRESSION: '(no corpora found)' co-rendered alongside a populated rules/orientation line: $(grep -A2 -B2 'no corpora found' "$crd" 2>/dev/null)"
else
  ok "'(no corpora found)' does NOT co-render with a populated rules/orientation line (HIGH-3 fixed)"
fi
rm -rf "$CR"

echo "== T04. Wall-clock (phases · machine vs owner) =="
WC="$(mktemp -d)"; ( cd "$WC" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$WC/.supervisor/logs"
printf '%s\n' '{"event":"agent_lifecycle","ts":"2026-10-01T10:00:00Z","state":"working","agent_id":"w1","agent_type":"loomwright:worker"}' \
  '{"event":"subtask_complete","ts":"2026-10-01T10:10:00Z","agent_id":"w1"}' \
  '{"event":"agent_lifecycle","ts":"2026-10-01T10:12:00Z","state":"working","agent_id":"r1","agent_type":"loomwright:code-reviewer"}' \
  '{"event":"agent_lifecycle","ts":"2026-10-01T10:17:00Z","state":"ended","agent_id":"r1"}' \
  '{"event":"session_end","ts":"2026-10-01T10:18:30Z","status":"completed","heal_decision":"PASS","heal_iterations":0}' \
  '{"event":"item_timing","ts":"2026-10-01T12:00:00Z","pr_url":"https://x/9","item":{"pick_to_park":{"seconds":3600},"owner_seconds":null,"machine_seconds":null,"owner_exact_share":null}}' \
  '{"event":"item_timing","ts":"2026-10-01T12:00:00Z","pr_url":"https://x/9","item":{"pick_to_park":{"seconds":3600},"owner_seconds":null,"machine_seconds":null,"owner_exact_share":null}}' > "$WC/.supervisor/logs/wc-a.jsonl"
# ^ the same PR's item_timing twice (a closeout re-run on a pre-idempotence log): ONE dashboard row
# Cross-file duplicate whose LEXICAL file order is the reverse of chronology (log names are UUIDs,
# unrelated to time): the NEWER row sits in wc-a.jsonl, the OLDER — different content — in
# wc-b.jsonl, so `cat *.jsonl` yields newest-first and a plain `group_by | last` keeps the stale one.
printf '%s\n' '{"event":"item_timing","ts":"2026-10-02T09:00:00Z","pr_url":"https://x/10","item":{"pick_to_park":{"seconds":7200},"owner_seconds":600,"machine_seconds":6600,"owner_exact_share":1}}' >> "$WC/.supervisor/logs/wc-a.jsonl"
printf '%s\n' '{"event":"item_timing","ts":"2026-10-01T09:00:00Z","pr_url":"https://x/10","item":{"pick_to_park":{"seconds":1800},"owner_seconds":null,"machine_seconds":null,"owner_exact_share":null}}' > "$WC/.supervisor/logs/wc-b.jsonl"
( cd "$WC" && bash "$BUILD" >/dev/null 2>&1 ); rc=$?
wd="$WC/.supervisor/insights/dashboard.md"
grep -qF "## Wall-clock (phases · machine vs owner)" "$wd" 2>/dev/null && ok "wall-clock section rendered" || no "wall-clock section missing"
grep -qF "| Execute (first worker → last subtask_complete) | 10m 0s | 10m 0s |" "$wd" 2>/dev/null && ok "execute span derived from the log (10m 0s)" || no "execute row: $(grep -F 'Execute (' "$wd" 2>/dev/null)"
grep -qF "| Phase 4.5 reviewer iterations (sum) | 5m 0s | 5m 0s |" "$wd" 2>/dev/null && ok "Phase 4.5 reviewer span (5m 0s)" || no "phase 4.5 row: $(grep -F 'Phase 4.5 reviewer' "$wd" 2>/dev/null)"
grep -qF "| Finalize (→ PR created) | not recorded | not recorded |" "$wd" 2>/dev/null && ok "null span (no pr_created row) renders 'not recorded', never 0" || no "finalize row: $(grep -F 'Finalize' "$wd" 2>/dev/null)"
grep -qF "| https://x/9 | 60m 0s | not recorded | not recorded | not recorded |" "$wd" 2>/dev/null && ok "item_timing row: pick→park shown, null owner/machine/exact 'not recorded'" || no "item row: $(grep -F 'https://x/9' "$wd" 2>/dev/null)"
[ "$(grep -cF '| https://x/9 |' "$wd" 2>/dev/null)" = 1 ] && ok "item_timing: a repeated row for one pr_url renders ONCE (deduped by pr_url)" || no "item_timing rows for https://x/9: $(grep -cF '| https://x/9 |' "$wd" 2>/dev/null)"
[ "$(grep -cF '| https://x/10 |' "$wd" 2>/dev/null)" = 1 ] && grep -qF "| https://x/10 | 120m 0s | 10m 0s | 110m 0s | 100% |" "$wd" 2>/dev/null && ok "item_timing: a cross-file duplicate keeps the NEWER row by ts, not the later file in glob order" || no "cross-file dedupe kept: $(grep -F 'https://x/10' "$wd" 2>/dev/null)"
[ "$rc" -eq 0 ] && ok "build-insights exits 0 with the wall-clock section" || no "rc=$rc"
rm -rf "$WC"

echo "== IQ01. findings-per-item metric (first-pass PASS rate + findings per item) =="
FM="$(mktemp -d)"; ( cd "$FM" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$FM/.supervisor/logs"
printf '%s\n' '{"ts":"2026-10-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":0,"heal_first_decision":"PASS","heal_new_findings":0}' > "$FM/.supervisor/logs/fm-a.jsonl"
printf '%s\n' '{"ts":"2026-10-02T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":2,"heal_first_decision":"FAIL","heal_new_findings":5}' > "$FM/.supervisor/logs/fm-b.jsonl"
# fm-c: an older event with neither field — must not count as a first-pass FAIL nor as 0 findings
printf '%s\n' '{"ts":"2026-10-03T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1}' > "$FM/.supervisor/logs/fm-c.jsonl"
( cd "$FM" && bash "$BUILD" >/dev/null 2>&1 )
fd="$FM/.supervisor/insights/dashboard.md"
grep -qF "| First-pass PASS rate (Phase 4.5 iteration 1) | 1/2 (50%) |" "$fd" 2>/dev/null && ok "first-pass PASS rate = 1/2 (absent-field run not counted)" || no "first-pass PASS rate wrong: $(grep -F 'First-pass' "$fd" 2>/dev/null)"
grep -qF "| Findings per item (new, all iterations) | 2.5 |" "$fd" 2>/dev/null && ok "findings per item = 2.5 (a 0 survives, absent run excluded)" || no "findings per item wrong: $(grep -F 'Findings per item' "$fd" 2>/dev/null)"
# a non-integer heal_new_findings (string / object) in ONE session must not blank the Summary table:
# a numeric string counts as its number, anything else is excluded (it once made `add` throw).
printf '%s\n' '{"ts":"2026-10-04T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":"1","heal_first_decision":"PASS","heal_new_findings":"1","subtasks_completed":"x","files_changed":{"n":1}}' > "$FM/.supervisor/logs/fm-d.jsonl"
printf '%s\n' '{"ts":"2026-10-05T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_first_decision":"PASS","heal_new_findings":"three","contract_violations":"two"}' > "$FM/.supervisor/logs/fm-e.jsonl"
( cd "$FM" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF "| Sessions | 5 |" "$fd" 2>/dev/null && grep -qF "| Findings per item (new, all iterations) | 2 |" "$fd" 2>/dev/null \
  && grep -qF "| Files changed (total) | 0 |" "$fd" 2>/dev/null \
  && ok "non-integer heal_new_findings / counts: the Summary still renders (numeric string counted, junk excluded ⇒ (0+5+1)/3 = 2)" \
  || no "Summary blanked or wrong by a non-integer field: $(sed -n '/## Summary/,/Completion/p' "$fd" 2>/dev/null | tr '\n' '~')"
rm -f "$FM/.supervisor/logs/fm-d.jsonl" "$FM/.supervisor/logs/fm-e.jsonl"
# a corpus carrying neither field → both render "not recorded", never 0
rm -f "$FM/.supervisor/logs/fm-a.jsonl" "$FM/.supervisor/logs/fm-b.jsonl"; ( cd "$FM" && bash "$BUILD" >/dev/null 2>&1 )
grep -qF "| First-pass PASS rate (Phase 4.5 iteration 1) | not recorded |" "$fd" 2>/dev/null && grep -qF "| Findings per item (new, all iterations) | not recorded |" "$fd" 2>/dev/null && ok "metric absent ⇒ 'not recorded'" || no "absent metric not rendered as 'not recorded'"
rm -rf "$FM"

echo "== TR08a. Per-session context size — over/under threshold, max-not-sum, remedy, override =="
# sess-big: the SAME agent snapshotted twice as its transcript grew (2.0 MB then 3.5 MB) plus a
# second 1.0 MB agent → largest transcript 3500000 (> the 3000000 default). A sum would read
# 6500000, so the row pins the max. sess-small: one 500000-byte line (under). sess-real: only a
# real-usage (proxy:false) line → "not sized", never a 0-byte row.
SC="$(mktemp -d)"; ( cd "$SC" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$SC/.supervisor/logs"
{
  printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-big","agent_id":"a1","ts":"2026-06-01T10:01:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":2000000}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-big","agent_id":"a1","ts":"2026-06-01T10:02:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":3500000}'
  printf '%s\n' '{"event":"token_ledger","session_id":"sess-big","agent_id":"a2","ts":"2026-06-01T10:03:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":1000000}'
} > "$SC/.supervisor/logs/sess-big.jsonl"
printf '%s\n' '{"event":"token_ledger","session_id":"sess-small","agent_id":"b1","ts":"2026-06-02T10:01:00Z","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":500000}' > "$SC/.supervisor/logs/sess-small.jsonl"
printf '%s\n' '{"event":"token_ledger","session_id":"sess-real","agent_id":"c1","ts":"2026-06-03T10:01:00Z","proxy":false,"input_tokens":10,"output_tokens":5}' > "$SC/.supervisor/logs/sess-real.jsonl"
scd="$SC/.supervisor/insights/dashboard.md"
( cd "$SC" && bash "$BUILD" >/dev/null 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && ok "build exits 0 (per-session size fixture)" || no "build rc != 0 (per-session size, rc=$rc)"
scsec="$(sed -n '/^### Per-session context size/,/^## Recent sessions/p' "$scd" 2>/dev/null)"
[ -n "$scsec" ] && ok "per-session context-size subsection rendered inside Token economics, before Recent sessions" || no "per-session subsection missing or misplaced"
grep -qF -- "**Sessions sized:** 2  ·  **Median (p50):** 500000 bytes  ·  **p90:** 3500000 bytes  ·  **Largest:** 3500000 bytes" < <(printf '%s' "$scsec") && ok "distribution line (2 sized, p50/p90/largest) correct" || no "distribution line wrong: $(grep -F 'Sessions sized' < <(printf '%s' "$scsec"))"
grep -qF -- "**Threshold:** >3000000 bytes (advisory starting value)  ·  **Over threshold:** 1 of 2 session(s)" < <(printf '%s' "$scsec") && ok "default threshold 3000000 flags 1 of 2 sessions" || no "threshold/over count wrong: $(grep -F 'Threshold' < <(printf '%s' "$scsec"))"
grep -qF "| sess-big | 3 | 3500000 | yes |" < <(printf '%s' "$scsec") && ok "sess-big row = largest snapshot (3500000), not the 6500000 sum, flagged" || no "sess-big row wrong (max-not-sum): $(grep -F 'sess-big' < <(printf '%s' "$scsec"))"
grep -qF "| sess-small | 1 | 500000 | — |" < <(printf '%s' "$scsec") && ok "sess-small row under threshold, not flagged" || no "sess-small row wrong"
sc_order="$(awk '/\| sess-big \|/{print "big";exit} /\| sess-small \|/{print "small";exit}' <<<"$scsec")"
[ "$sc_order" = "big" ] && ok "largest session listed first" || no "per-session table order wrong (got: ${sc_order:-none})"
grep -qF "**Remedy:** split long runs at a natural checkpoint" < <(printf '%s' "$scsec") && grep -qF '`/handoff`' < <(printf '%s' "$scsec") && ok "remedy line (with /handoff) shown when a session is over threshold" || no "remedy line missing despite an over-threshold session"
grep -qF "**Not sized here:** 1 session(s) have only real-usage" < <(printf '%s' "$scsec") && ok "real-usage-only session reported as not sized" || no "real-only session not reported"
grep -qF "| sess-real |" < <(printf '%s' "$scsec") && no "real-usage-only session rendered as a byte row" || ok "real-usage-only session has no fabricated byte row"
# Override above sess-big's size → nothing flagged, remedy withdrawn.
( cd "$SC" && SESSION_CONTEXT_THRESHOLD_BYTES=4000000 bash "$BUILD" >/dev/null 2>&1 )
scsec="$(sed -n '/^### Per-session context size/,/^## Recent sessions/p' "$scd" 2>/dev/null)"
grep -qF -- "**Threshold:** >4000000 bytes (advisory starting value)  ·  **Over threshold:** 0 of 2 session(s)" < <(printf '%s' "$scsec") && ok "SESSION_CONTEXT_THRESHOLD_BYTES override applies (0 of 2)" || no "threshold override did not apply"
grep -qF "**Remedy:**" < <(printf '%s' "$scsec") && no "remedy shown with no session over threshold" || ok "no remedy line when nothing is over threshold"
grep -qF "No session over the threshold." < <(printf '%s' "$scsec") && ok "under-threshold note rendered" || no "under-threshold note missing"
# Non-numeric override → falls back to the documented default.
( cd "$SC" && SESSION_CONTEXT_THRESHOLD_BYTES=lots bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "**Threshold:** >3000000 bytes" "$scd" 2>/dev/null && ok "non-numeric override falls back to 3000000" || no "non-numeric override fallback wrong"
# All-numeric but over-long (17 digits, past the 16-char guard) → also the default, never used as
# the threshold. The dashboard is removed first so a stale 3000000 render cannot satisfy the grep.
rm -f "$scd"; ( cd "$SC" && SESSION_CONTEXT_THRESHOLD_BYTES=12345678901234567 bash "$BUILD" >/dev/null 2>&1 )
grep -qF -- "**Threshold:** >3000000 bytes" "$scd" 2>/dev/null && ok "over-long numeric override falls back to 3000000" || no "over-long numeric override fallback wrong"
rm -rf "$SC"

echo "== TR08b. Per-session context size — no data renders an honest note, never a zero =="
# (i) no token_ledger at all.
SN="$(mktemp -d)"; ( cd "$SN" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$SN/.supervisor/logs"
printf '%s\n' '{"ts":"2026-06-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$SN/.supervisor/logs/sess-sn.jsonl"
( cd "$SN" && bash "$BUILD" >/dev/null 2>&1 ); rc=$?
snsec="$(sed -n '/^### Per-session context size/,/^## Recent sessions/p' "$SN/.supervisor/insights/dashboard.md" 2>/dev/null)"
[ "$rc" -eq 0 ] && ok "build exits 0 with no ledger (per-session)" || no "build rc != 0 (no ledger, rc=$rc)"
grep -qF "No per-session data — no \`token_ledger\` events recorded yet" < <(printf '%s' "$snsec") && ok "no-ledger case renders the no-data note" || no "no-ledger no-data note missing"
grep -qF "Sessions sized" < <(printf '%s' "$snsec") && no "no-ledger case printed a sessions count (fake zero)" || ok "no-ledger case prints no count"
# (ii) ledger present but only real-usage lines → nothing to size in bytes.
printf '%s\n' '{"event":"token_ledger","session_id":"sess-sn","agent_id":"r1","proxy":false,"input_tokens":3,"output_tokens":4}' >> "$SN/.supervisor/logs/sess-sn.jsonl"
( cd "$SN" && bash "$BUILD" >/dev/null 2>&1 )
snsec="$(sed -n '/^### Per-session context size/,/^## Recent sessions/p' "$SN/.supervisor/insights/dashboard.md" 2>/dev/null)"
grep -qF "No transcript-byte (proxy) ledger lines — no session can be sized in bytes." < <(printf '%s' "$snsec") && ok "real-usage-only corpus renders the no-proxy note" || no "no-proxy note missing"
grep -qF "Sessions sized" < <(printf '%s' "$snsec") && no "real-usage-only corpus printed a sessions count (fake zero)" || ok "real-usage-only corpus prints no count"
grep -qF "**Not sized here:** 1 session(s)" < <(printf '%s' "$snsec") && ok "real-usage-only corpus still names the unsized session" || no "unsized-session line missing (real-only corpus)"
rm -rf "$SN"

echo "== AS03. Per-item cost — read-token-ledger.sh --per-item table inside Token economics (AC6) =="
# Fixture: loomwright/scripts/token-ledger-fixtures/per-item/ (run.md + session logs + synthetic
# transcripts). build-insights takes no arguments, so the transcripts are pointed at with
# LOOMWRIGHT_CC_PROJECTS_DIR (and HOME is a sandbox) — the real home projects dir is never read.
PIF="$HERE/token-ledger-fixtures/per-item"
PC="$(mktemp -d)"; ( cd "$PC" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$PC/.supervisor/logs" "$PC/.supervisor/automate" "$PC/home"
cp "$PIF/session-logs/"* "$PC/.supervisor/logs/"
printf '%s\n' '{"ts":"2026-10-14T02:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS"}' > "$PC/.supervisor/logs/sess-pc.jsonl"
cp "$PIF/run.md" "$PC/.supervisor/automate/run.md"
printf 'not a run file\n' > "$PC/.supervisor/automate/run.supervisor-result.md"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" bash "$BUILD" >/dev/null 2>&1 ); rc=$?
pcd="$PC/.supervisor/insights/dashboard.md"
[ "$rc" -eq 0 ] && ok "build exits 0 (per-item cost fixture)" || no "build rc != 0 (per-item cost, rc=$rc)"
pc_order="$(awk '/^## Token economics$/{t=NR} /^### Per-item cost/{p=NR} /^### Per-session context size/{s=NR} /^## Recent sessions$/{r=NR} END{print t+0,p+0,s+0,r+0}' "$pcd")"
set -- $pc_order
[ "$1" -gt 0 ] && [ "$2" -gt "$1" ] && [ "$3" -gt "$2" ] && [ "$4" -gt "$3" ] && ok "### Per-item cost sits inside Token economics, before Per-session context size" || no "per-item placement wrong (TE=$1 PI=$2 PS=$3 Recent=$4)"
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF "| **.supervisor/requirements/a.md** | 10-13 15:33:58 → 10-14 01:00:27 | 9h 26m 29s | 29510 (main 28210) | 289 (main 276) | 8 | 7000 | code-reviewer 800/8; worker 500/5 |" < <(printf '%s' "$pcsec") \
  && ok "dashboard renders the reader's item row (real-usage totals from the fixture transcripts)" || no "item row missing: $(grep -F 'a.md' < <(printf '%s' "$pcsec") | head -1)"
grep -qF "| ↳ Phase 4.5 | 10-13 16:27:01 → 17:52:01 | 1h 25m 0s |" < <(printf '%s' "$pcsec") && ok "phase rows rendered under the item" || no "phase rows missing"
grep -qF "Context tokens (real usage)" < <(printf '%s' "$pcsec") && ok "token columns labelled real usage" || no "real-usage label missing"
grep -qF "| **.supervisor/requirements/c.md** | no transcripts | no transcripts |" < <(printf '%s' "$pcsec") && ok "the no-transcript item renders a no-number row" || no "no-transcript row missing"
grep -qF "**No transcripts:** 1 item(s) above resolved to no Claude Code transcript" < <(printf '%s' "$pcsec") && ok "honest no-transcripts note rendered (never a zero)" || no "no-transcripts note missing: $(grep -F 'No transcripts' < <(printf '%s' "$pcsec"))"
grep -qF "run.supervisor-result" < <(printf '%s' "$pcsec") && no "a sidecar .md was costed as a run file" || ok "sidecar run-dir .md files are not costed"
pc_note="$(grep -n 'Phase rows need not add up to the item row:\*\*' < <(printf '%s' "$pcsec") | cut -d: -f1)"
pc_last_row="$(grep -n '^| ' < <(printf '%s' "$pcsec") | tail -1 | cut -d: -f1)"
[ -n "$pc_note" ] && [ -n "$pc_last_row" ] && [ "$pc_note" -gt "$pc_last_row" ] \
  && ok "a note under the per-item table says phase rows need not add up to the item row" || no "phase-sum note missing or above the table (note=$pc_note last_row=$pc_last_row)"
# PER_ITEM_COST_RUNS: only the most recent N run files (by name) are costed; 0 ⇒ a note, no table.
cp "$PIF/run.md" "$PC/.supervisor/automate/zz-later.md"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" PER_ITEM_COST_RUNS=1 bash "$BUILD" >/dev/null 2>&1 )
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF '**Run `zz-later`**' < <(printf '%s' "$pcsec") && ! grep -qF '**Run `run`**' < <(printf '%s' "$pcsec") \
  && ok "PER_ITEM_COST_RUNS=1 costs only the most recent run file" || no "PER_ITEM_COST_RUNS=1: $(grep -F '**Run' < <(printf '%s' "$pcsec"))"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" PER_ITEM_COST_RUNS=0 bash "$BUILD" >/dev/null 2>&1 )
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF "Per-item cost not computed — \`PER_ITEM_COST_RUNS=0\`." < <(printf '%s' "$pcsec") && ! grep -qF "| Item / phase |" < <(printf '%s' "$pcsec") \
  && ok "PER_ITEM_COST_RUNS=0 ⇒ a note, no table" || no "PER_ITEM_COST_RUNS=0: $pcsec"
# Reader absent next to the builder ⇒ a note, the build still succeeds.
PCB="$(mktemp -d)"; cp "$BUILD" "$PCB/build-insights.sh"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" bash "$PCB/build-insights.sh" >/dev/null 2>&1 ); rc=$?
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
[ "$rc" -eq 0 ] && grep -qF "Per-item cost unavailable — \`read-token-ledger.sh\` is not next to this builder" < <(printf '%s' "$pcsec") \
  && ok "reader absent ⇒ unavailable note, build exits 0" || no "reader-absent case (rc=$rc): $pcsec"
rm -rf "$PCB"
rm -f "$PC/.supervisor/automate/zz-later.md"
# A --parallel wave in the primary: parent run.md + its lane file run-L1.md (glob order puts
# run-L1.md BEFORE run.md). PER_ITEM_COST_RUNS counts RUNS, so =1 costs run + its lane, the
# older aa-old run is dropped, and the lane-picked parent item names its lane (not "not picked").
cp "$PIF/lane/run-L1.md" "$PC/.supervisor/automate/run-L1.md"
cp "$PIF/run.md" "$PC/.supervisor/automate/aa-old.md"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" PER_ITEM_COST_RUNS=1 bash "$BUILD" >/dev/null 2>&1 )
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF '**Run `run`**' < <(printf '%s' "$pcsec") && grep -qF '**Run `run-L1`**' < <(printf '%s' "$pcsec") && ! grep -qF '**Run `aa-old`**' < <(printf '%s' "$pcsec") \
  && ok "PER_ITEM_COST_RUNS=1 selects one RUN: the parent and its -L<n> lane file, not the older run" || no "run selection: $(grep -F '**Run' < <(printf '%s' "$pcsec"))"
[ "$(grep -n '\*\*Run `run`\*\*' < <(printf '%s' "$pcsec") | cut -d: -f1)" -lt "$(grep -n '\*\*Run `run-L1`\*\*' < <(printf '%s' "$pcsec") | cut -d: -f1)" ] \
  && ok "the parent's table comes before its lane's" || no "parent/lane order wrong"
grep -qF "| **.supervisor/requirements/e.md** | picked in lane run-L1 |" < <(printf '%s' "$pcsec") \
  && ! grep -qF "| **.supervisor/requirements/e.md** | not picked |" < <(printf '%s' "$pcsec") \
  && ok "a lane-picked parent item reads 'picked in lane run-L1', never 'not picked'" || no "lane item on the parent: $(grep -F 'e.md' < <(printf '%s' "$pcsec") | head -2)"
grep -qF "| **.supervisor/requirements/e.md** | 10-15 08:00:00 → 09:05:00 | 1h 5m 0s | 50 (main 50) |" < <(printf '%s' "$pcsec") \
  && ok "the lane file's table carries the item's cost" || no "lane cost row missing: $(grep -F 'e.md' < <(printf '%s' "$pcsec"))"
rm -f "$PC/.supervisor/automate/run-L1.md" "$PC/.supervisor/automate/aa-old.md"
# Transcript present but no usage record in the item window ⇒ a no-number row + its own note.
PCQ="$(mktemp -d)"; cp -R "$PIF/projects/." "$PCQ/"
printf '%s\n' '{"type":"user","timestamp":"2026-10-14T11:10:00Z","message":{"role":"user","content":"hi"}}' > "$PCQ/-fixture-proj/cccccccc-0000-4000-8000-000000000001.jsonl"
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PCQ" bash "$BUILD" >/dev/null 2>&1 )
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF "| **.supervisor/requirements/c.md** | no usage in window |" < <(printf '%s' "$pcsec") \
  && grep -qF "**No usage in window:** 1 item(s) above have transcripts" < <(printf '%s' "$pcsec") \
  && ok "no usage in the item window ⇒ no-number row + its own note" || no "no-usage-in-window: $(grep -F -e 'c.md' -e 'No usage' < <(printf '%s' "$pcsec"))"
rm -rf "$PCQ"
# No run file → an honest note, no table.
rm -f "$PC/.supervisor/automate/"*.md
( cd "$PC" && HOME="$PC/home" LOOMWRIGHT_CC_PROJECTS_DIR="$PIF/projects" bash "$BUILD" >/dev/null 2>&1 )
pcsec="$(sed -n '/^### Per-item cost/,/^### Per-session context size/p' "$pcd" 2>/dev/null)"
grep -qF "No \`/automate\` run file in \`.supervisor/automate/\` to cost yet." < <(printf '%s' "$pcsec") && ! grep -qF "| Item / phase |" < <(printf '%s' "$pcsec") \
  && ok "no run file ⇒ note, no table" || no "no-run-file case: $pcsec"
rm -rf "$PC"

echo "== E. malformed / non-object session-log lines are skipped per line (fix-now E) =="
# A killed session's truncated last line, or a bare non-object line, must not abort the whole read:
# it once dropped the session_end after it (Sessions undercounted) and every later item_timing row.
ML="$(mktemp -d)"; ( cd "$ML" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$ML/.supervisor/logs"
printf '%s\n' '{"event":"item_timing","ts":"2026-10-0' \
  '{"ts":"2026-10-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":0}' > "$ML/.supervisor/logs/ml-a.jsonl"
printf '%s\n' '{"ts":"2026-10-02T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":0}' \
  '42' \
  '{"event":"item_timing","ts":"2026-10-02T12:00:00Z","pr_url":"https://x/12","item":{"pick_to_park":{"seconds":600},"owner_seconds":null,"machine_seconds":null,"owner_exact_share":null}}' > "$ML/.supervisor/logs/ml-b.jsonl"
( cd "$ML" && bash "$BUILD" >/dev/null 2>&1 ); rc=$?
md="$ML/.supervisor/insights/dashboard.md"
grep -qF "| Sessions | 2 |" "$md" 2>/dev/null && ok "a truncated line BEFORE a session_end does not drop that session (2 sessions)" || no "sessions after a malformed line: $(grep -F '| Sessions |' "$md" 2>/dev/null)"
grep -qF "| https://x/12 | 10m 0s | not recorded | not recorded | not recorded |" "$md" 2>/dev/null && ok "item_timing after a truncated + a non-object line still renders" || no "item_timing lost after malformed lines: $(grep -F 'item_timing' "$md" 2>/dev/null | head -2)"
[ "$rc" -eq 0 ] && ok "build-insights exits 0 over malformed lines" || no "rc=$rc"
rm -rf "$ML"

echo "== SC. stranded close-outs are their own bucket, not Failed, and out of the completion rate =="
# close-stranded-run.sh writes status failed + reason session_ended_without_completion for a session
# that ended without its own session_end. On 2026-10-02 every "failed" session was one of these and
# the completion rate read 48%. A failed record with any OTHER reason is still a failure.
SC="$(mktemp -d)"; ( cd "$SC" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$SC/.supervisor/logs"
printf '%s\n' '{"ts":"2026-10-01T10:00:00Z","event":"session_end","status":"completed","heal_decision":"PASS","heal_iterations":1,"plugin_version":"17.0.0"}' > "$SC/.supervisor/logs/sc-done.jsonl"
printf '%s\n' '{"ts":"2026-10-01T11:00:00Z","event":"session_end","status":"failed","reason":"heal_exhausted","heal_decision":"FAIL","heal_iterations":3,"plugin_version":"17.0.0"}' > "$SC/.supervisor/logs/sc-real-fail.jsonl"
printf '%s\n' '{"ts":"2026-10-01T12:00:00Z","event":"session_end","type":"session_end","session_id":"sc-str-a","status":"failed","reason":"session_ended_without_completion","plugin_version":"17.0.0"}' > "$SC/.supervisor/logs/sc-str-a.jsonl"
printf '%s\n' '{"ts":"2026-10-01T13:00:00Z","event":"session_end","type":"session_end","session_id":"sc-str-b","status":"failed","reason":"session_ended_without_completion"}' > "$SC/.supervisor/logs/sc-str-b.jsonl"
( cd "$SC" && bash "$BUILD" >/dev/null 2>&1 )
scd="$SC/.supervisor/insights/dashboard.md"
grep -qF "| Sessions | 4 |" "$scd" 2>/dev/null && ok "SC: all four sessions are counted" || no "SC: session count wrong"
grep -qF "| Failed | 1 |" "$scd" 2>/dev/null && ok "SC: only the genuine failure is Failed (stranded excluded)" || no "SC: Failed still counts stranded close-outs: $(grep -F '| Failed |' "$scd")"
grep -qE "^\| Stranded close-outs .*\| 2 \|$" "$scd" 2>/dev/null && ok "SC: the two stranded close-outs are reported on their own line" || no "SC: stranded line missing or wrong"
grep -qF "| **Completion rate** | **50%** |" "$scd" 2>/dev/null && ok "SC: completion rate = 1 completed / 2 non-stranded = 50%" || no "SC: completion rate wrong: $(grep -F 'Completion rate' "$scd")"
grep -qF "| 17.0.0 | 2 | 50% |" "$scd" 2>/dev/null && ok "SC: the per-version row excludes the stamped stranded close-out" || no "SC: per-version 17.0.0 row wrong: $(grep -F '| 17.0.0 |' "$scd")"
# Anchored to a row START: other sections (e.g. the Feature scorecard's `unknown` cost cells) carry
# "| unknown |" mid-row; only the per-version table has a row whose first cell is `unknown`.
if grep -qE "^\| unknown \|" "$scd" 2>/dev/null; then no "SC: an unstamped stranded close-out still lands in the per-version unknown row"; else ok "SC: no unknown per-version row from the unstamped stranded close-out"; fi
grep -qF "reason: session_ended_without_completion" "$SC/.supervisor/insights/runs/sc-str-a.md" 2>/dev/null && ok "SC: the stranded run note carries its reason" || no "SC: stranded run note lacks its reason"
grep -qF "stranded close-out" "$SC/.supervisor/insights/runs/sc-str-a.md" 2>/dev/null && ok "SC: the stranded run note says it is a stranded close-out" || no "SC: stranded run note unlabeled"
rm -rf "$SC"

echo "== KS. knowledge-source tags are normalized at read time (old logs aggregate) =="
# The same source arrived as project_memory and project-memory and split its count. The base tag
# is lower-cased with '-' → '_'; the ':<qualifier>' is kept verbatim (paths are case-sensitive).
KS="$(mktemp -d)"; ( cd "$KS" && git init -q && git config user.email t@t && git config user.name t && echo x>f && git add f && git commit -qm i )
mkdir -p "$KS/.supervisor/logs"
printf '%s\n' '{"ts":"2026-10-02T10:00:00Z","event":"session_end","status":"completed","knowledge_sources_used":["project_memory","house_rules","prior-churn"]}' > "$KS/.supervisor/logs/ks-n1.jsonl"
printf '%s\n' '{"ts":"2026-10-02T11:00:00Z","event":"session_end","status":"completed","knowledge_sources_used":["project-memory","House-Rules","prior_churn","twin:scripts/Build-Insights.sh"]}' > "$KS/.supervisor/logs/ks-n2.jsonl"
printf '%s\n' '{"ts":"2026-10-02T12:00:00Z","event":"session_end","status":"completed","knowledge_sources_used":[" Project_Memory ","project-memory","house-rules:Process"]}' > "$KS/.supervisor/logs/ks-n3.jsonl"
( cd "$KS" && bash "$BUILD" >/dev/null 2>&1 )
ksd="$KS/.supervisor/insights/dashboard.md"
grep -qF "| project_memory | 3 |" "$ksd" 2>/dev/null && ok "KS: project_memory / project-memory / Project_Memory aggregate to ONE row of 3" || no "KS: project_memory row wrong: $(grep -iF 'project' "$ksd" | head -3)"
grep -qF "| house_rules | 2 |" "$ksd" 2>/dev/null && ok "KS: house_rules / House-Rules aggregate to one row" || no "KS: house_rules row wrong"
grep -qF "| prior_churn | 2 |" "$ksd" 2>/dev/null && ok "KS: prior_churn / prior-churn aggregate to one row" || no "KS: prior_churn row wrong"
grep -qF "| house_rules:Process | 1 |" "$ksd" 2>/dev/null && ok "KS: the qualifier is kept verbatim (house_rules:Process)" || no "KS: qualifier not kept verbatim"
grep -qF "| twin:scripts/Build-Insights.sh | 1 |" "$ksd" 2>/dev/null && ok "KS: a twin:<path> qualifier keeps its case and hyphens" || no "KS: twin path qualifier was rewritten"
if grep -qE "^\| (project-memory|prior-churn|house-rules) \|" "$ksd" 2>/dev/null; then no "KS: a hyphenated spelling still has its own row"; else ok "KS: no hyphenated spelling keeps a row of its own"; fi
grep -qF -- "- **Knowledge sources:** project_memory, house_rules:Process" "$KS/.supervisor/insights/runs/ks-n3.md" 2>/dev/null && ok "KS: a tag repeated within one run (after normalizing) is listed once" || no "KS: per-run dedupe wrong: $(grep -F 'Knowledge sources' "$KS/.supervisor/insights/runs/ks-n3.md")"
rm -rf "$KS"

echo "== build-insights.sh parses under /bin/bash (stock macOS bash 3.2 ends a <( ) at a bare case-pattern ')') =="
if [ -x /bin/bash ]; then
  /bin/bash -n "$BUILD" 2>/dev/null && ok "/bin/bash -n build-insights.sh" || no "build-insights.sh does not parse under /bin/bash: $(/bin/bash -n "$BUILD" 2>&1 | head -2)"
else
  ok "/bin/bash absent — parse check skipped"
fi

echo
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
