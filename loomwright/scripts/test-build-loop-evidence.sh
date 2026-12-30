#!/usr/bin/env bash
# test-build-loop-evidence.sh — fixture-driven self-tests for build-loop-evidence.sh, the
# READ-ONLY unattended-quality funnel builder. Builds ISOLATED temp fixture state-dirs
# (session logs + postmortem + heal-signal JSONL, and a temp git repo with a synthetic
# merged PR whose branch carries drain-cycle commits) so it NEVER touches real .supervisor/
# data. Mirrors the test-add-rule.sh harness convention. Exit 0 = all pass, 1 = any failure
# (the BUILDER is always-exit-0 fail-safe; this SELF-TEST is allowed to fail loudly).
#
# Covers:
#   (1) funnel table renders (header + fixture run row) against a full fixture state-dir.
#   (2) FALSE-ZERO RULE: a fixture PR with 0 GitHub review rounds but 3 consecutive
#       <=6-line drain-cycle commits on its (true-merge) PR branch is classified NOT clean.
#   (3) missing postmortem file => labeled insufficient_data present, exit 0.
#   (4) --state-dir pointing at a NONEXISTENT dir => graceful labeled output, exit 0.
#   (5) --jsonl emits parseable JSON lines (jq empty passes; a type:"run" line exists).
#   (6) a STRING-typed usage FIELD in a token_ledger line degrades to 0 (per-field type
#       guard) — the file's session_end run still renders, numeric fields still counted.
#   (7) a file the runs-extraction jq CANNOT process (non-object "usage") produces a
#       LABELED Data-quality note ("log file <name> unparseable ...") and exit 0 — its
#       runs are omitted but never silently dropped.
#   (8) a 2-run log file's ledger sum is counted ONCE in the era total (no N-fold inflation).
#   (9) durable=no path: a follow-up `fix:`-subject commit within 14 days touching the
#       SAME file as the landed PR => `no (follow-up fix ... touched same files <14d)`
#       plus the hot-file-sensitivity Data-quality note.
#  (10) squash-merge path: a PR landed as a single non-merge "(#N)" commit => landed=yes,
#       drain-cycle commit signal degraded with the LABELED "squash-merged PRs collapse
#       branch history" Data-quality note (clean falls back to fix_cycles/heal_iterations).
#  (11) landed edge paths: a pr_url with NO matching commit in history => no(not_in_history)
#       (durable "-"); a run with NO pr_url at all => insufficient_data(no_pr_url).
#  (13) postmortem join is FLOOR-RAISING (max review_rounds, tie-break latest ts), not
#       first-wins: two ledger lines sharing one repo#number (a degraded /automate
#       learning-emit line followed by its corrective complete line) must report the
#       TRUE higher round count, not the stale older one; plus the tie-break and
#       null-review_rounds arms of the max_by key. Asserted against the real builder.
#  (12) era_of branches (via --jsonl): plugin_version 15.12.0 => post_orientation_memos;
#       version-less run with a parseable ts in a fallback window => date_fallback:-labeled
#       era bucket; no version AND no parseable ts => unknown bucket — each with its
#       labeled Data-quality note.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILDER="$SCRIPT_DIR/build-loop-evidence.sh"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT" 2>/dev/null' EXIT

if ! command -v jq >/dev/null 2>&1; then
  echo "test-build-loop-evidence: jq absent on this host — builder degrades to a labeled skeleton; skipping data assertions."
  echo "RESULT: 0 passed, 0 failed (jq absent, vacuous)"
  exit 0
fi

run_builder() {
  # Usage: run_builder [args...] → sets OUT and RC. Always via `bash` (never inline-sourced).
  OUT="$(bash "$BUILDER" "$@" 2>/dev/null)"; RC=$?
}

# ---------------------------------------------------------------------------- fixture A: full
# Temp git repo with a synthetic PR #7 merged via a TRUE merge commit whose branch carries
# one feature commit + 3 consecutive tiny (<=6 line) drain-cycle-style fix commits.
REPO="$ROOT/repo"
mkdir -p "$REPO"
(
  cd "$REPO" || exit 1
  git init -q
  git config user.email t@t
  git config user.name t
  printf 'line1\nline2\nline3\n' > a.txt
  git add a.txt && git commit -qm "init"
  git checkout -q -b topic
  printf 'a lot of feature content\n%s\n' "$(seq 1 20)" > feature.txt
  git add feature.txt && git commit -qm "feat: add widget feature"
  echo "tweak1" >> a.txt && git add a.txt && git commit -qm "fix(review): address claude-bot finding round 1"
  echo "tweak2" >> a.txt && git add a.txt && git commit -qm "fix(review): address claude-bot finding round 2"
  echo "tweak3" >> a.txt && git add a.txt && git commit -qm "fix(review): drain cycle nit round 3"
  git checkout -q - >/dev/null 2>&1 || git checkout -q master 2>/dev/null || git checkout -q main
  git merge -q --no-ff -m "Merge pull request #7 from acme/topic" topic
) >/dev/null 2>&1

SD_A="$REPO/.supervisor"
mkdir -p "$SD_A/logs" "$SD_A/postmortem" "$SD_A/heal-signal"
cat > "$SD_A/logs/fixture-session.jsonl" <<'EOF'
{"ts":"2026-07-05T10:00:00Z","event":"session_start","session_id":"fixture-session"}
{"ts":"2026-07-05T10:30:00Z","event":"token_ledger","session_id":"fixture-session","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":120000}
{"ts":"2026-07-05T11:00:00Z","event":"session_end","task_id":"fixture-run","status":"completed","branch":"feature/widget","pr_url":"https://github.com/acme/widgets/pull/7","heal_decision":"PASS","heal_iterations":1,"rubric_score":"5/5","plugin_version":"15.4.0"}
not-json-garbage-line-must-be-skipped
EOF
# GitHub review rounds = 0 for PR #7 — the false-zero case rests on the drain-cycle commits.
cat > "$SD_A/postmortem/results.jsonl" <<'EOF'
{"schema_version":1,"ts":"2026-07-05T12:00:00Z","repo":"acme/widgets","number":7,"review_rounds":0,"categories":[],"self_heal_misses":0,"changed_paths":["a.txt"],"summary":"fixture"}
EOF
cat > "$SD_A/heal-signal/results.jsonl" <<'EOF'
{"schema_version":1,"recorded_at":"2026-07-05T13:00:00Z","repos":["widgets"],"n":5,"tp":1,"fp":0,"fn":2,"tn":2,"recall_pct":33,"false_positive_pct":0,"coverage_pct":50}
EOF

# ============================================================================
echo "== (1) funnel table renders against the full fixture =="
run_builder --state-dir "$SD_A"
if [ "$RC" -eq 0 ] \
   && grep -Fq "| run | version | landed | clean | durable | cheap |" < <(printf '%s\n' "$OUT") \
   && grep -Fq "fixture-run" < <(printf '%s\n' "$OUT"); then
  ok "funnel table header + fixture run row rendered (rc=0)"
else
  no "funnel table did not render (rc=$RC)"
fi
if grep -Fq "## Data quality" < <(printf '%s\n' "$OUT"); then
  ok "Data quality section present"
else
  no "Data quality section missing"
fi

# ============================================================================
echo "== (2) FALSE-ZERO RULE: 0 review rounds + 3 drain-cycle commits => NOT clean =="
row="$(printf '%s\n' "$OUT" | grep -F "| fixture-run |" | head -1)"
if grep -Fq "drain_cycle_commits" < <(printf '%s\n' "$row") \
   && grep -Eq '\| no \([^)]*drain_cycle_commits[^)]*\) \|' < <(printf '%s\n' "$row"); then
  ok "fixture PR classified NOT clean via drain_cycle_commits despite 0 GitHub rounds"
else
  no "false-zero rule failed — row: $row"
fi
if grep -Fq "| yes |" < <(printf '%s\n' "$row"); then
  ok "fixture PR classified landed=yes (merge commit found)"
else
  no "fixture PR not detected as landed — row: $row"
fi

# ============================================================================
echo "== (3) missing postmortem file => insufficient_data label, exit 0 =="
# Fixture B: logs only, parent deliberately NOT a git repo, no postmortem/ at all.
SD_B="$ROOT/plain/.supervisor"
mkdir -p "$SD_B/logs"
cat > "$SD_B/logs/solo.jsonl" <<'EOF'
{"ts":"2026-06-10T11:00:00Z","event":"session_end","task_id":"solo-run","status":"completed","pr_url":"https://github.com/acme/widgets/pull/9","heal_decision":"PASS","heal_iterations":0,"plugin_version":"14.30.0"}
EOF
run_builder --state-dir "$SD_B"
if [ "$RC" -eq 0 ] && grep -Fq "insufficient_data" < <(printf '%s\n' "$OUT"); then
  ok "missing postmortem => insufficient_data label present, rc=0"
else
  no "missing postmortem handling wrong (rc=$RC)"
fi
if grep -q "postmortem/results.jsonl absent" < <(printf '%s\n' "$OUT"); then
  ok "Data quality names the absent postmortem file"
else
  no "Data quality does not mention absent postmortem"
fi

# ============================================================================
echo "== (4) --state-dir at a NONEXISTENT dir => graceful labeled output, exit 0 =="
run_builder --state-dir "$ROOT/does/not/exist"
if [ "$RC" -eq 0 ] \
   && grep -Fq "insufficient_data" < <(printf '%s\n' "$OUT") \
   && grep -Fq "state dir not found" < <(printf '%s\n' "$OUT"); then
  ok "nonexistent state dir => labeled output, rc=0"
else
  no "nonexistent state dir not handled gracefully (rc=$RC)"
fi

# ============================================================================
echo "== (5) --jsonl emits parseable JSON lines =="
run_builder --state-dir "$SD_A" --jsonl
if [ "$RC" -eq 0 ] && [ -n "$OUT" ] && printf '%s\n' "$OUT" | jq empty >/dev/null 2>&1; then
  ok "--jsonl output parses (jq empty, rc=0)"
else
  no "--jsonl output does not parse (rc=$RC)"
fi
if grep -Fq "fixture-run" < <(printf '%s\n' "$OUT" | jq -r 'select(.type=="run") | .run' 2>/dev/null); then
  ok "--jsonl carries a type:run line for the fixture run"
else
  no "--jsonl missing the type:run line"
fi
if grep -Fq "drain_cycle_commits" < <(printf '%s\n' "$OUT" | jq -r 'select(.type=="run") | .clean' 2>/dev/null); then
  ok "--jsonl run line preserves the false-zero NOT-clean classification"
else
  no "--jsonl run line lost the NOT-clean classification"
fi

# ============================================================================
echo "== (6) string-typed usage FIELD => per-field guard, run still renders =="
# Fixture D: one ledger line whose input_tokens is a STRING — must degrade that field to 0,
# keep the numeric output_tokens (500), and still render the file's session_end run.
SD_D="$ROOT/strfield/.supervisor"
mkdir -p "$SD_D/logs"
cat > "$SD_D/logs/strfield.jsonl" <<'EOF'
{"ts":"2026-07-06T10:00:00Z","event":"token_ledger","session_id":"strfield","proxy":false,"usage":{"input_tokens":"not-a-number","output_tokens":500}}
{"ts":"2026-07-06T11:00:00Z","event":"session_end","task_id":"strfield-run","status":"completed","pr_url":"https://github.com/acme/widgets/pull/21","heal_iterations":0,"plugin_version":"15.4.0"}
EOF
run_builder --state-dir "$SD_D"
if [ "$RC" -eq 0 ] && grep -Fq "strfield-run" < <(printf '%s\n' "$OUT"); then
  ok "session_end run renders despite string-typed usage field (rc=0)"
else
  no "string-typed usage field aborted the file's runs (rc=$RC)"
fi
if grep -Fq "real:500t" < <(printf '%s\n' "$OUT"); then
  ok "numeric usage field still counted (real:500t), string field degraded to 0"
else
  no "expected real:500t (string field->0, numeric field kept) not found"
fi

# ============================================================================
echo "== (7) pipeline-unparseable file => LABELED DQ note, runs omitted, exit 0 =="
# Fixture E: "usage" is a non-object STRING — indexing it aborts the extraction jq for the
# whole file. The abort must be LABELED under Data quality (never silent), rc still 0.
SD_E="$ROOT/badusage/.supervisor"
mkdir -p "$SD_E/logs"
cat > "$SD_E/logs/bad-usage.jsonl" <<'EOF'
{"ts":"2026-07-06T10:00:00Z","event":"token_ledger","session_id":"badusage","proxy":false,"usage":"corrupt-string-not-an-object"}
{"ts":"2026-07-06T11:00:00Z","event":"session_end","task_id":"ghost-run","status":"completed","pr_url":"https://github.com/acme/widgets/pull/22","heal_iterations":0,"plugin_version":"15.4.0"}
EOF
run_builder --state-dir "$SD_E"
if [ "$RC" -eq 0 ] \
   && grep -Fq "log file bad-usage.jsonl unparseable" < <(printf '%s\n' "$OUT"); then
  ok "abort is LABELED (log file bad-usage.jsonl unparseable ... runs omitted), rc=0"
else
  no "unparseable file not labeled in Data quality (rc=$RC)"
fi
if ! grep -Fq "ghost-run" < <(printf '%s\n' "$OUT"); then
  ok "unparseable file's runs omitted from the funnel (ghost-run absent)"
else
  no "ghost-run rendered despite the extraction abort"
fi

# ============================================================================
echo "== (8) 2-run file's ledger sum counted ONCE in era total =="
# Fixture F: ONE log file, ONE proxy ledger line (50000 bytes), TWO session_end runs
# (distinct PRs, same era). Era advisory_tokens must be proxy:50000B — NOT 100000.
SD_F="$ROOT/tworuns/.supervisor"
mkdir -p "$SD_F/logs"
cat > "$SD_F/logs/two-runs.jsonl" <<'EOF'
{"ts":"2026-07-06T09:00:00Z","event":"token_ledger","session_id":"tworuns","proxy":true,"token_proxy_kind":"transcript_bytes","token_proxy_transcript_bytes":50000}
{"ts":"2026-07-06T10:00:00Z","event":"session_end","task_id":"run-one","status":"completed","pr_url":"https://github.com/acme/widgets/pull/31","heal_iterations":0,"plugin_version":"15.4.0"}
{"ts":"2026-07-06T11:00:00Z","event":"session_end","task_id":"run-two","status":"completed","pr_url":"https://github.com/acme/widgets/pull/32","heal_iterations":0,"plugin_version":"15.4.0"}
EOF
run_builder --state-dir "$SD_F"
if [ "$RC" -eq 0 ] \
   && grep -Fq "run-one" < <(printf '%s\n' "$OUT") \
   && grep -Fq "run-two" < <(printf '%s\n' "$OUT"); then
  ok "both runs of the 2-run file render (rc=0)"
else
  no "2-run fixture rows missing (rc=$RC)"
fi
if grep -Fq "proxy:50000B" < <(printf '%s\n' "$OUT") \
   && ! grep -Fq "proxy:100000B" < <(printf '%s\n' "$OUT"); then
  ok "era total counts the file's 50000B exactly once (no 2x inflation)"
else
  no "era token total inflated or missing — expected proxy:50000B, not proxy:100000B"
fi
if grep -Fq "era totals count each file's sum exactly ONCE" < <(printf '%s\n' "$OUT"); then
  ok "Data quality note explains the once-per-file attribution"
else
  no "once-per-file attribution note missing from Data quality"
fi

# ============================================================================
# Fixture G: second temp git repo exercising the CLASSIFICATION branches the published
# SPIKE verdicts rest on (durable=no, squash-merge landing, not-in-history). Commit dates
# are PINNED via GIT_COMMITTER_DATE so the durable 14-day window is deterministic forever:
#   - PR #11 lands via a TRUE merge commit at 2026-06-01; a follow-up `fix:`-subject commit
#     at 2026-06-03 (inside the window) touches the SAME file (b.txt) => durable=no.
#   - PR #12 lands SQUASH-style: a single non-merge commit "feat: add c widget (#12)"
#     touching only c.txt (no overlap with the follow-up fix) => durable=yes, and the
#     drain-cycle commit signal is unavailable (labeled under Data quality).
#   - PR #99 has NO landing commit in this repo's history at all.
REPO2="$ROOT/repo2"
mkdir -p "$REPO2"
(
  cd "$REPO2" || exit 1
  git init -q
  git config user.email t@t
  git config user.name t
  export GIT_AUTHOR_DATE="2026-06-01T10:00:00Z" GIT_COMMITTER_DATE="2026-06-01T10:00:00Z"
  printf 'b1\nb2\n' > b.txt
  git add b.txt && git commit -qm "init"
  git checkout -q -b topic11
  echo "feature eleven" >> b.txt && git add b.txt && git commit -qm "feat: widget eleven"
  git checkout -q - >/dev/null 2>&1 || git checkout -q master 2>/dev/null || git checkout -q main
  git merge -q --no-ff -m "Merge pull request #11 from acme/topic11" topic11
  echo "c" > c.txt && git add c.txt && git commit -qm "feat: add c widget (#12)"
  export GIT_AUTHOR_DATE="2026-06-03T10:00:00Z" GIT_COMMITTER_DATE="2026-06-03T10:00:00Z"
  echo "hotfix" >> b.txt && git add b.txt && git commit -qm "fix: hotpatch widget eleven regression"
) >/dev/null 2>&1

SD_G="$REPO2/.supervisor"
mkdir -p "$SD_G/logs" "$SD_G/postmortem"
cat > "$SD_G/logs/g.jsonl" <<'EOF'
{"ts":"2026-06-01T12:00:00Z","event":"session_end","task_id":"g-eleven","status":"completed","pr_url":"https://github.com/acme/widgets/pull/11","heal_iterations":0,"plugin_version":"15.4.0"}
{"ts":"2026-06-01T13:00:00Z","event":"session_end","task_id":"g-twelve","status":"completed","pr_url":"https://github.com/acme/widgets/pull/12","heal_iterations":0,"plugin_version":"15.4.0"}
{"ts":"2026-06-01T14:00:00Z","event":"session_end","task_id":"g-ghost","status":"completed","pr_url":"https://github.com/acme/widgets/pull/99","heal_iterations":0,"plugin_version":"15.4.0"}
EOF
cat > "$SD_G/postmortem/results.jsonl" <<'EOF'
{"schema_version":1,"ts":"2026-06-02T12:00:00Z","repo":"acme/widgets","number":11,"review_rounds":0,"categories":[],"changed_paths":["b.txt"],"summary":"fixture"}
{"schema_version":1,"ts":"2026-06-02T12:00:00Z","repo":"acme/widgets","number":12,"review_rounds":0,"categories":[],"changed_paths":["c.txt"],"summary":"fixture"}
EOF

echo "== (9) durable=no: follow-up fix commit <14d touching the same file =="
run_builder --state-dir "$SD_G"
row11="$(printf '%s\n' "$OUT" | grep -F "| g-eleven |" | head -1)"
if [ "$RC" -eq 0 ] \
   && grep -Fq "no (follow-up fix " < <(printf '%s\n' "$row11") \
   && grep -Fq "touched same files <14d)" < <(printf '%s\n' "$row11"); then
  ok "PR #11 durable=no (follow-up fix ... touched same files <14d), rc=0"
else
  no "durable=no branch not taken — row: $row11 (rc=$RC)"
fi
if grep -Fq "durable is a file-overlap heuristic and is SENSITIVE to hot shared files" < <(printf '%s\n' "$OUT"); then
  ok "hot-file-sensitivity dq_once note present alongside durable=no"
else
  no "hot-file-sensitivity Data-quality note missing"
fi

# ============================================================================
echo "== (10) squash-merge landing: landed=yes, drain-cycle signal labeled unavailable =="
row12="$(printf '%s\n' "$OUT" | grep -F "| g-twelve |" | head -1)"
if grep -Fq "| yes | yes | yes |" < <(printf '%s\n' "$row12"); then
  ok "squash-landed PR #12: landed=yes, clean=yes, durable=yes (no file overlap with the fix)"
else
  no "squash-merge row wrong — row: $row12"
fi
if grep -Fq "squash-merged PRs collapse branch history — drain-cycle commit signal unavailable there (clean relies on fix_cycles/heal_iterations for those)" < <(printf '%s\n' "$OUT"); then
  ok "squash drain-cycle degradation LABELED under Data quality (exact builder string)"
else
  no "squash-merge Data-quality note missing"
fi

# ============================================================================
echo "== (11) landed edges: not-in-history and no-pr_url =="
row99="$(printf '%s\n' "$OUT" | grep -F "| g-ghost |" | head -1)"
if grep -Fq "| no(not_in_history) |" < <(printf '%s\n' "$row99") \
   && grep -Fq "| - |" < <(printf '%s\n' "$row99"); then
  ok "PR #99 with no landing commit => landed=no(not_in_history), durable '-'"
else
  no "not-in-history branch wrong — row: $row99"
fi

# ============================================================================
# Fixture H: era_of branches — three version/date shapes, parent deliberately NOT a git
# repo (era bucketing is git-independent; these runs also carry NO pr_url, which doubles
# as the landed=insufficient_data(no_pr_url) edge assertion).
SD_H="$ROOT/eras/.supervisor"
mkdir -p "$SD_H/logs"
cat > "$SD_H/logs/era-a.jsonl" <<'EOF'
{"ts":"2026-07-20T10:00:00Z","event":"session_end","task_id":"era-post-memos","status":"completed","plugin_version":"15.12.0"}
EOF
cat > "$SD_H/logs/era-b.jsonl" <<'EOF'
{"ts":"2026-07-10T10:00:00Z","event":"session_end","task_id":"era-datefallback","status":"completed"}
EOF
cat > "$SD_H/logs/era-c.jsonl" <<'EOF'
{"event":"session_end","task_id":"era-unknown","status":"completed"}
EOF

echo "== (12) era_of branches: version bucket, date fallback, unknown =="
run_builder --state-dir "$SD_H" --jsonl
if [ "$RC" -eq 0 ] \
   && [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-post-memos") | .era' 2>/dev/null)" = "post_orientation_memos" ]; then
  ok "plugin_version 15.12.0 bucketed post_orientation_memos (rc=0)"
else
  no "15.12.0 era bucket wrong (rc=$RC)"
fi
if [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-datefallback") | .era' 2>/dev/null)" = "post_rules_seams" ] \
   && [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-datefallback") | .version' 2>/dev/null)" = "date_fallback:2026-07-10" ]; then
  ok "version-less run bucketed by ship-date fallback (post_rules_seams, date_fallback: label)"
else
  no "date-fallback era branch wrong"
fi
if grep -Fq "bucketed by ship-date fallback (labeled date_fallback)" < <(printf '%s\n' "$OUT" | jq -r 'select(.type=="data_quality") | .notes[]' 2>/dev/null); then
  ok "date-fallback dq_once note present"
else
  no "date-fallback Data-quality note missing"
fi
if [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-unknown") | .era' 2>/dev/null)" = "unknown" ] \
   && [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-unknown") | .version' 2>/dev/null)" = "unknown" ]; then
  ok "no-version no-parseable-ts run lands in the unknown bucket (version unknown)"
else
  no "unknown era branch wrong"
fi
if grep -Fq "lack BOTH plugin_version and a parseable ts — era bucket unknown" < <(printf '%s\n' "$OUT" | jq -r 'select(.type=="data_quality") | .notes[]' 2>/dev/null); then
  ok "unknown-era dq_once note present"
else
  no "unknown-era Data-quality note missing"
fi
if [ "$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="era-post-memos") | .landed' 2>/dev/null)" = "insufficient_data(no_pr_url)" ]; then
  ok "run with NO pr_url => landed=insufficient_data(no_pr_url)"
else
  no "no-pr_url landed label wrong"
fi

# ============================================================================
echo "== (13) postmortem join is FLOOR-RAISING, not first-wins =="
# The ledger can legitimately hold MORE THAN ONE data line under the same repo#number:
# a /pr-postmortem re-gather, or an /automate `learning-emit` DEGRADED line (its one
# `gh pr view` fetch failed, so changed_paths is empty) followed by its corrective
# COMPLETE line. `repo`/`number` are derived from pr_url INDEPENDENTLY of that fetch
# (skills/automate-loop/SKILL.md 6), so a degraded line is NOT quarantined under `#0` --
# both lines really do share this join key. PM_JSON is streamed in ledger APPEND order,
# so a first-wins join (`| head -1`, what this script used to do) returns the OLDER
# degraded line and silently reports a STALE, lower review-round count once a resume adds
# fix cycles between the two emits. review_rounds is a documented FLOOR, so the
# representative entry must be max review_rounds (tie-break latest ts).
#
# Asserted against the REAL builder via --jsonl -- deliberately NOT a hand-copied jq
# mirror of the join expression, which could drift from the script it models (the same
# reasoning test-automate-helpers.sh F12 applies to read-postmortem.sh).
SD_PM="$ROOT/state-pm"; mkdir -p "$SD_PM/logs" "$SD_PM/postmortem"
cat > "$SD_PM/logs/pm-session.jsonl" <<'EOF'
{"ts":"2026-07-06T10:00:00Z","event":"session_start","session_id":"pm-session"}
{"ts":"2026-07-06T11:00:00Z","event":"session_end","task_id":"pm-run","status":"completed","branch":"feature/pm","pr_url":"https://github.com/acme/widgets/pull/9","heal_decision":"PASS","heal_iterations":1,"rubric_score":"5/5","plugin_version":"15.4.0"}
EOF
# APPEND ORDER IS LOAD-BEARING: the degraded line (review_rounds 2) is written FIRST, so a
# first-wins join necessarily returns 2. The corrective complete line (review_rounds 5,
# later ts) is second. Both carry repo acme/widgets + number 9 -- one join key.
cat > "$SD_PM/postmortem/results.jsonl" <<'EOF'
{"schema_version":1,"ts":"2026-07-06T12:00:00Z","repo":"acme/widgets","number":9,"review_rounds":2,"categories":[{"round":2,"class":"drain_churn","flow_stage":"self_heal"}],"self_heal_misses":1,"changed_paths":[],"summary":"degraded emit","source":"automate_drain"}
{"schema_version":1,"ts":"2026-07-06T12:30:00Z","repo":"acme/widgets","number":9,"review_rounds":5,"categories":[{"round":5,"class":"drain_churn","flow_stage":"self_heal"}],"self_heal_misses":1,"changed_paths":["src/x.ts"],"summary":"corrective emit","source":"automate_drain"}
EOF

# Control: the fixture really does model the trap -- two lines, ONE join key, and the
# FIRST in append order carries the stale 2. Without this, (13) could pass vacuously.
PM_N="$(wc -l < "$SD_PM/postmortem/results.jsonl" | tr -d ' ')"
PM_KEYS="$(jq -s '[ .[] | ((.repo|ascii_downcase) + "#" + (.number|tostring)) ] | unique | length' < "$SD_PM/postmortem/results.jsonl" 2>/dev/null)"
PM_FIRST_RR="$(head -1 "$SD_PM/postmortem/results.jsonl" | jq -r '.review_rounds')"

run_builder --state-dir "$SD_PM" --jsonl
PM_RR="$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="pm-run") | .review_rounds' 2>/dev/null | head -1)"
if [ "$RC" -eq 0 ] && [ "$PM_N" = "2" ] && [ "$PM_KEYS" = "1" ] && [ "$PM_FIRST_RR" = "2" ] \
   && [ "$PM_RR" = "5" ]; then
  ok "floor-raising join: two lines share repo#number, first-in-file carries the stale 2, builder reports the true 5"
else
  no "floor-raising join wrong (rc=$RC lines='$PM_N' join_keys='$PM_KEYS' first_rr='$PM_FIRST_RR' builder_rr='$PM_RR')"
fi

# (13b) Tie-break + null-handling, still against the real builder: equal review_rounds must
# fall back to the LATEST ts, and a null/absent review_rounds must never outrank a real
# count (`// -1` sorts it lowest) -- the two arms of the max_by key that (13) alone can't
# distinguish. The richer classes value proves WHICH line was picked.
SD_PM2="$ROOT/state-pm2"; mkdir -p "$SD_PM2/logs" "$SD_PM2/postmortem"
cp "$SD_PM/logs/pm-session.jsonl" "$SD_PM2/logs/pm-session.jsonl"
cat > "$SD_PM2/postmortem/results.jsonl" <<'EOF'
{"schema_version":1,"ts":"2026-07-06T12:00:00Z","repo":"acme/widgets","number":9,"review_rounds":null,"categories":[{"round":1,"class":"nullrounds","flow_stage":"self_heal"}],"self_heal_misses":0,"changed_paths":[],"summary":"null rounds"}
{"schema_version":1,"ts":"2026-07-06T12:10:00Z","repo":"acme/widgets","number":9,"review_rounds":3,"categories":[{"round":3,"class":"older_tie","flow_stage":"self_heal"}],"self_heal_misses":0,"changed_paths":["src/a.ts"],"summary":"tie, older"}
{"schema_version":1,"ts":"2026-07-06T12:20:00Z","repo":"acme/widgets","number":9,"review_rounds":3,"categories":[{"round":3,"class":"newer_tie","flow_stage":"self_heal"}],"self_heal_misses":0,"changed_paths":["src/b.ts"],"summary":"tie, newer"}
EOF
run_builder --state-dir "$SD_PM2" --jsonl
PM2_RR="$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="pm-run") | .review_rounds' 2>/dev/null | head -1)"
PM2_CLS="$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run" and .run=="pm-run") | .classes' 2>/dev/null | head -1)"
if [ "$RC" -eq 0 ] && [ "$PM2_RR" = "3" ] && [ "$PM2_CLS" = "newer_tie" ]; then
  ok "floor-raising join: null review_rounds never outranks a real count, and an exact tie breaks to the LATEST ts"
else
  no "tie-break/null-handling wrong (rc=$RC rr='$PM2_RR' classes='$PM2_CLS')"
fi

# ============================================================================
# Fixture S: stranded close-outs. close-stranded-run.sh writes status failed + reason
# session_ended_without_completion for a session that stopped without its own session_end. That
# is not a run, so it must not enter the funnel's denominators; it is counted under Data quality.
SD_S="$ROOT/stranded/.supervisor"
mkdir -p "$SD_S/logs"
cat > "$SD_S/logs/real.jsonl" <<'EOF'
{"ts":"2026-07-20T10:00:00Z","event":"session_end","task_id":"real-run","status":"completed","plugin_version":"15.12.0"}
EOF
cat > "$SD_S/logs/stranded-only.jsonl" <<'EOF'
{"ts":"2026-07-20T11:00:00Z","event":"session_end","type":"session_end","session_id":"stranded-only","status":"failed","reason":"session_ended_without_completion","plugin_version":"15.12.0"}
EOF
cat > "$SD_S/logs/stranded-two.jsonl" <<'EOF'
{"ts":"2026-07-20T12:00:00Z","event":"session_end","type":"session_end","session_id":"stranded-two","status":"failed","reason":"session_ended_without_completion"}
EOF

echo "== (14) stranded close-outs are excluded from the funnel and counted under Data quality =="
run_builder --state-dir "$SD_S" --jsonl
S_RUNS="$(printf '%s\n' "$OUT" | jq -r 'select(.type=="run") | .run' 2>/dev/null | grep -c . | tr -d '[:space:]')"
S_ERA="$(printf '%s\n' "$OUT" | jq -r 'select(.type=="era_bucket") | .runs' 2>/dev/null | paste -sd, -)"
if [ "$RC" -eq 0 ] && [ "$S_RUNS" = "1" ] && [ "$S_ERA" = "1" ]; then
  ok "only the real run is a funnel row and an era-bucket member (stranded close-outs excluded)"
else
  no "stranded close-outs still counted as runs (rc=$RC runs=$S_RUNS era_runs=$S_ERA)"
fi
run_builder --state-dir "$SD_S"
if grep -Fq "2 stranded close-out record(s)" < <(printf '%s\n' "$OUT"); then
  ok "the excluded stranded close-outs are counted under Data quality, not dropped silently"
else
  no "no Data quality note for the stranded close-outs"
fi

# ============================================================================
# Run endings come from the run files (.supervisor/automate/<run id>.md); a session log only adds what it
# alone knows. Fixture R holds every ending a run file can state, no session log, and real merges in git.
# A run is one item worked on in one run file.
is() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 — got: $2 want: $3"; fi; }
runs() { printf '%s\n' "$OUT" | jq -s -c "[.[] | select(.type==\"run\")] | $1" 2>/dev/null; }
ends() { printf '%s\n' "$OUT" | jq -c "select(.type==\"run_endings\") | $1" 2>/dev/null; }
U="https://github.com/acme/widgets/pull"
rf() { # rf <dir> <run id> <status> <queue rows> <progress lines>
  mkdir -p "$1/automate"
  printf '# Automate Run: %s\n## Status: %s\n## Source\n- folder r\n## Run Config\n- mode: safe\n## Queue\n%s\n## Current\n- item: null | status: null | pr: null | branch: null\n- pause_reason: null\n## Progress\n%s\n' \
    "$2" "$3" "$4" "$5" > "$1/automate/$2.md"
}
merged_item() { # merged_item <item> <pr> <hh>
  printf -- '- 2026-12-01T%s:00:00Z picked %s\n- 2026-12-01T%s:10:00Z session_id s%s (%s) phase=supervisor\n- 2026-12-01T%s:20:00Z ran /autonomous → PR %s/%s (completed)\n- 2026-12-01T%s:30:00Z parked awaiting_merge — PR %s/%s READY\n- 2026-12-01T%s:40:00Z closeout %s/%s: closeout: synced — main at abc' \
    "$3" "$1" "$3" "$2" "$1" "$3" "$U" "$2" "$3" "$U" "$2" "$3" "$U" "$2"
}

REPO3="$ROOT/repo3"; SD_R="$REPO3/.supervisor"; mkdir -p "$SD_R/postmortem"
(
  cd "$REPO3" || exit 1
  git init -q; git config user.email t@t; git config user.name t
  export GIT_AUTHOR_DATE="2026-12-01T10:00:00Z" GIT_COMMITTER_DATE="2026-12-01T10:00:00Z"
  for n in 0 1 2 3; do echo "$n" > "f$n.txt"; git add "f$n.txt"; git commit -qm "feat: part $n (#20$n)"; done
) >/dev/null 2>&1
# One run with two items; a parent with two lanes; an item retired, one skipped, one never picked.
rf "$SD_R" automate-2026-12-01-010000 "done" "- [x] r/a.md
- [x] r/b.md
- [x] r/gone.md  # abandoned: retired by the owner
- [ ] r/later.md" "$(merged_item r/a.md 200 01)
$(merged_item r/b.md 201 02)"
rf "$SD_R" automate-2026-12-02-010000 "done" "- [x] r/c.md
- [x] r/d.md  # skipped: retried by hand" "- 2026-12-02T01:00:00Z run created"
rf "$SD_R" automate-2026-12-02-010000-L1 "done" "- [x] r/c.md" "$(merged_item r/c.md 202 03)"
rf "$SD_R" automate-2026-12-02-010000-L2 "running" "- [ ] r/d.md" "- 2026-12-02T02:00:00Z picked r/d.md
- 2026-12-02T03:00:00Z ran /autonomous — no PR: checkpoint (stopped)"
# Still open: one waits for its merge, one is paused, one is working.
rf "$SD_R" automate-2026-12-03-010000 "running" "- [ ] r/e.md" "- 2026-12-03T01:00:00Z picked r/e.md
- 2026-12-03T01:20:00Z ran /autonomous → PR $U/300 (completed)
- 2026-12-03T01:30:00Z parked awaiting_merge — PR $U/300 READY"
rf "$SD_R" automate-2026-12-03-020000 "paused" "- [ ] r/f.md" "- 2026-12-03T02:00:00Z picked r/f.md"
rf "$SD_R" automate-2026-12-03-030000 "running" "- [ ] r/g.md" "- 2026-12-03T03:00:00Z picked r/g.md"
# Finished: one names no PR, one names a PR that neither the file nor history shows as merged.
rf "$SD_R" automate-2026-12-04-020000 "done" "- [x] r/i.md" "- 2026-12-04T02:00:00Z picked r/i.md
- 2026-12-04T02:20:00Z ran /autonomous → PR $U/500 (completed)"
rf "$SD_R" automate-2026-12-04-010000 "done" "- [x] r/h.md" "- 2026-12-04T01:00:00Z picked r/h.md"
cat > "$SD_R/postmortem/results.jsonl" <<'EOF'
{"schema_version":1,"ts":"2026-12-01T12:00:00Z","repo":"acme/widgets","number":200,"review_rounds":3,"categories":[]}
{"schema_version":1,"ts":"2026-12-01T12:00:00Z","repo":"acme/widgets","number":201,"review_rounds":0,"categories":[]}
EOF

echo "== (15) finished runs are counted from the run files when no log has an ending =="
BEFORE="$(find "$SD_R" -type f -exec cksum {} \; | sort)"
run_builder --state-dir "$SD_R" --jsonl
is "five finished runs: two items, one lane, one without a PR, one with no merge on record (rc=$RC)" "$(runs '[length, ([.[].item]|sort)]')" '[5,["r/a.md","r/b.md","r/c.md","r/h.md","r/i.md"]]'
is "each finished run once, a lane's item never again in its parent" "$(runs '[.[]|select(.item=="r/c.md")|.run_id]')" '["automate-2026-12-02-010000-L1"]'
is "merged is known where the file or history says so" "$(runs '[.[]|{(.item):.landed}]|add')" '{"r/a.md":"yes","r/b.md":"yes","r/c.md":"yes","r/h.md":"insufficient_data(no_pr_url)","r/i.md":"insufficient_data(no_merge_record)"}'
is "open, paused, waiting, skipped and never picked items are named, not counted as finished" \
  "$(ends '[.finished,.merged,.not_finished,.never_picked]')" \
  '[5,3,{"abandoned":0,"skipped":1,"paused":1,"waiting":1,"running":1,"not_done":0},{"abandoned":1,"skipped":0,"queued":1}]'
is "the output says what a run is" "$(ends '.run_is|test("one item")')" 'true'

echo "== (16) what only a log knows is no data without one, never 0, and never averaged as 0 =="
is "no log: cost, repair rounds and self-review rounds are not recorded" \
  "$(runs '[.[]|[.cheap,.fix_cycles,.heal_iterations,.rubric_score]]|unique')" '[["insufficient_data","-","-","-"]]'
is "0 review rounds with no record of repairs is not called clean" "$(runs '.[]|select(.item=="r/b.md")|.clean')" '"insufficient_data(fix_rounds_not_recorded)"'
is "an average says how many runs it is from" \
  "$(printf '%s\n' "$OUT" | jq -c 'select(.type=="era_bucket")|[.runs,.avg_review_rounds,.avg_review_rounds_runs,.avg_heal_iterations,.avg_heal_iterations_runs,.fix_cycles,.advisory_tokens]')" \
  '["5","1.5","2","-","0","-","insufficient_data"]'
is "nothing under the state dir was written" "$(find "$SD_R" -type f -exec cksum {} \; | sort)" "$BEFORE"

echo "== (17) a run in both a log and a run file is one run, and the log adds its own figures =="
SD_J="$ROOT/joined/.supervisor"; mkdir -p "$ROOT/joined"; cp -R "$SD_R" "$SD_J"; mkdir -p "$SD_J/logs"
cat > "$SD_J/logs/s200.jsonl" <<EOF
{"ts":"2026-12-01T01:15:00Z","event":"token_ledger","proxy":false,"usage":{"output_tokens":700}}
{"ts":"2026-12-01T01:20:00Z","event":"session_end","task_id":"task-a","session_id":"s200","status":"completed","pr_url":"$U/200","heal_iterations":2,"plugin_version":"19.0.0"}
EOF
# A session of an item the run file calls unfinished, and one the log alone has.
printf '{"ts":"2026-12-03T01:20:00Z","event":"session_end","task_id":"task-e","status":"completed","pr_url":"%s/300"}\n' "$U" > "$SD_J/logs/s300.jsonl"
printf '{"ts":"2026-12-05T01:20:00Z","event":"session_end","task_id":"task-z","status":"completed","pr_url":"%s/400"}\n' "$U" > "$SD_J/logs/s400.jsonl"
# The same item without a PR in the log: joined by its session id.
printf '{"ts":"2026-12-04T01:20:00Z","event":"session_end","task_id":"task-h","session_id":"sh","status":"failed"}\n' > "$SD_J/logs/sh.jsonl"
printf -- '- 2026-12-04T01:10:00Z session_id sh (r/h.md) phase=supervisor\n' >> "$SD_J/automate/automate-2026-12-04-010000.md"
# An item whose first PR was replaced: the session that made the first one is still the item's.
sed -i.bak "s|^- 2026-12-01T02:20:00Z ran|- 2026-12-01T02:15:00Z ran /autonomous → PR $U/199 (replaced)\\
&|" "$SD_J/automate/automate-2026-12-01-010000.md" && rm "$SD_J/automate/automate-2026-12-01-010000.md.bak"
printf '{"ts":"2026-12-01T02:15:00Z","event":"session_end","task_id":"task-b","status":"completed","pr_url":"%s/199"}\n' "$U" > "$SD_J/logs/s199.jsonl"
run_builder --state-dir "$SD_J" --jsonl
is "six runs, not nine" "$(runs '[.[]|[.item,.source]]|sort')" \
  '[["-","log"],["r/a.md","run_file+log"],["r/b.md","run_file+log"],["r/c.md","run_file"],["r/h.md","run_file+log"],["r/i.md","run_file"]]'
is "the log's figures and its name for the run are kept" "$(runs '.[]|select(.item=="r/a.md")|[.run,.version,.cheap,.heal_iterations,.fix_cycles]')" \
  '["task-a","19.0.0","real:700t","2","0"]'
is "the session of an unfinished run is said, not counted" "$(ends '[.sessions_of_unfinished_runs,.not_finished.waiting]')" '[1,1]'
grep -Fq "1 session log ending(s) belong to a run its run file does not call finished" < <(printf '%s\n' "$OUT") \
  && ok "…with a note" || no "no note for the session of an unfinished run"

echo "== (18) one PR in two run files, or an item checked off twice, is one run =="
SD_K="$ROOT/twice/.supervisor"
rf "$SD_K" automate-2026-12-01-010000 "done" "- [x] r/a.md" "$(merged_item r/a.md 200 01)"
rf "$SD_K" automate-2026-12-02-010000 "done" "- [x] r/a.md" "$(merged_item r/a.md 200 05)"
rf "$SD_K" automate-2026-12-03-010000 "done" "- [x] r/a.md" "- 2026-12-03T01:00:00Z picked r/a.md"
run_builder --state-dir "$SD_K" --jsonl
is "one run, and the two repeats are said" "$(runs length) $(ends .counted_once)" '1 2'

echo "== (19) the result files add self-review and repair rounds, for their own PR only =="
SD_L="$ROOT/results/.supervisor"
rf "$SD_L" automate-2026-12-01-010000 "done" "- [x] r/a.md
- [x] r/b.md" "$(merged_item r/a.md 200 01)
$(merged_item r/b.md 201 02)"
printf 'SUPERVISOR_RESULT:\n  schema_version: 1\n  status: completed\n  pr_url: "%s/201"\n  heal_iterations: 1\n  rubric_score: null\n' "$U" > "$SD_L/automate/automate-2026-12-01-010000.supervisor-result.md"
printf 'REVIEW_HEAL_RESULT:\n  schema_version: 2\n  decision: READY\n  pr_url: "%s/201"\n  fix_cycles: 2\n' "$U" > "$SD_L/automate/automate-2026-12-01-010000.review-heal-result.md"
run_builder --state-dir "$SD_L" --jsonl
is "the last item has them, the earlier one has no data" "$(runs '[.[]|[.item,.heal_iterations,.fix_cycles,.rubric_score]]|sort')" \
  '[["r/a.md","-","-","-"],["r/b.md","1","2","-"]]'

echo "== (20) early run files, and files that are odd, half written or unreadable =="
SD_O="$ROOT/odd/.supervisor"
rf "$SD_O" automate-2026-07-01-010000 "done" "- [x] q/one.md
- [x] q/two.md (PR #7 MERGED → abc1234)
- [x] q/three.md  # abandoned: dropped" "- 2026-07-01 11:18 drain READY"
rf "$SD_O" automate-2026-09-01-010000 "done" "- [x] long/path/short.md" "- 2026-09-01T01:00:00Z picked short.md"
printf '# Automate Run: cut\n## Queue\n- [x' > "$SD_O/automate/automate-2026-12-01-020000.md"
printf '\377\000\001## Queue\n' > "$SD_O/automate/automate-2026-12-01-030000.md"
mkdir "$SD_O/automate/automate-2026-12-01-040000.md"
mkfifo "$SD_O/automate/automate-2026-12-01-050000.md"
printf '# Automate Run: x\n## Status: done\n## Queue\n- [x] r/\033[31m|pipe.md\n## Progress\n- 2026-12-01T06:00:00Z picked r/\033[31m|pipe.md\n' > "$SD_O/automate/automate-2026-12-01-060000.md"
run_builder --state-dir "$SD_O" --jsonl
is "an early file's checked items count, by its own words (rc=$RC)" "$(runs '[.[]|select(.run_id|startswith("automate-2026-07"))|[.item,.landed,.version]]|sort')" \
  '[["q/one.md","insufficient_data(no_pr_url)","date_fallback:2026-07-01"],["q/two.md","yes(run_file)","date_fallback:2026-07-01"]]'
is "a short name in a pick is the Queue's item, once" "$(runs '[.[]|select(.run_id|startswith("automate-2026-09"))|.item]')" '["long/path/short.md"]'
is "a folder and a pipe in a run file's place are unreadable, not waited for" "$(ends .unreadable_run_files)" '2'
is "no control character is printed" "$(runs '[.[]|select(.item|explode|any(. < 32))]|length')" '0'
run_builder --state-dir "$SD_O"
is "a table row keeps its six columns" "$(printf '%s\n' "$OUT" | sed -n '/^## Per-run/,/^## Era/p' | grep '^|' | awk -F'|' '{print NF}' | sort -u)" '8'

echo "== (20b) a close-out belongs to the item whose PR it names, also when the next item was picked before it =="
SD_N="$ROOT/late/.supervisor"
rf "$SD_N" automate-2026-12-01-010000 "done" "- [x] r/a.md
- [ ] r/b.md" "- 2026-12-01T01:00:00Z picked r/a.md
- 2026-12-01T01:20:00Z ran /autonomous → PR $U/200 (completed)
- 2026-12-01T02:00:00Z picked r/b.md
- 2026-12-01T02:01:00Z closeout $U/200: closeout: synced — main at abc"
rf "$SD_N" automate-2026-12-02-010000 "done" "- [x] new/place/c.md" "- 2026-12-02T01:00:00Z picked old/c.md"
run_builder --state-dir "$SD_N" --jsonl
is "the first item merged, the second is not done, and a moved item counts once" \
  "$(runs '[.[]|[.item,.ending]]|sort') $(ends .not_finished.not_done)" '[["new/place/c.md","done"],["r/a.md","merged"]] 1'

echo "== (21) without python3 the logs are still read, and the gap is said =="
NOPY="$ROOT/nopy"; mkdir -p "$NOPY"
printf '#!/bin/sh\nexit 127\n' > "$NOPY/python3"; chmod +x "$NOPY/python3"
OUT="$(PATH="$NOPY:$PATH" bash "$BUILDER" --state-dir "$SD_J" --jsonl 2>/dev/null)"; RC=$?
is "the log's runs, rc=0" "$RC $(runs length)" '0 5'
grep -Fq "run files could not be read" < <(printf '%s\n' "$OUT") && ok "…with a note" || no "no note that the run files were not read"

# ============================================================================
echo ""
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] || exit 1
exit 0
