#!/usr/bin/env bash
# test-lookup-batching-pins.sh — static pin test: reviewers and fixers batch their look-ups and read
# their rules once.
#
# Pins the prompt TEXT of two rules on the surfaces that carry them:
#   PART 1  the batching + no-re-read rule, one line in each look-up-heavy prompt:
#           agents/plan-reviewer.md (§"Mission"), agents/code-reviewer.md (§"Critical Rules"), the
#           Phase 4.5 fix `Task(` prompt in skills/self-heal-advisory/SKILL.md (its `Task:` list) and
#           agents/worker.md (§"Steps 2–4", its "Working efficiently" block). Each line names
#           INDEPENDENT look-ups only and lets a dependent one run after the look-up it needs; the
#           fix-task and worker lines (the prompts that edit) also let them re-read a file they edited.
#   PART 2  the read-once rule for the Phase 4.5 protocol on both Supervisor surfaces
#           (commands/supervisor.md, agents/supervisor.md): read once at phase entry, again only after a
#           compaction, in ONE sentence that is the same literal on both surfaces; the per-iteration
#           read qualifier on the command surface and the "used on every iteration" cell of SKILL.md's
#           file index are gone.
#   PART 3  mutation control: deleting the line that carries each pinned needle (one row per surface
#           above) from a TEMP copy must make this test fail. A positive control
#           (unmutated temp copies) must pass first, and every mutant must be non-empty and differ from
#           its original, so a broken harness cannot report a false kill.
#
# EXPLICIT LIMIT: this pins prose only. That an agent batches its look-ups, or that Supervisor reads the
# protocol once, is model behaviour, measured on a real run (docs/evidence/reviewers-batch-lookups-read-once.md).
#
# Env overrides (PART 3's re-invocation only): PIN_PLAN_REVIEWER, PIN_CODE_REVIEWER, PIN_SELF_HEAL,
# PIN_WORKER, PIN_SUPERVISOR_COMMAND, PIN_SUPERVISOR_AGENT, PIN_NO_MUTATION=1 (skip PART 3 in the child).
# bash 3.2 / BSD userland safe; paths from $BASH_SOURCE so it runs from any CWD.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
PR="${PIN_PLAN_REVIEWER:-$PLUGIN/agents/plan-reviewer.md}"
CR="${PIN_CODE_REVIEWER:-$PLUGIN/agents/code-reviewer.md}"
SHA="${PIN_SELF_HEAL:-$PLUGIN/skills/self-heal-advisory/SKILL.md}"
WK="${PIN_WORKER:-$PLUGIN/agents/worker.md}"
SVC="${PIN_SUPERVISOR_COMMAND:-$PLUGIN/commands/supervisor.md}"
SVA="${PIN_SUPERVISOR_AGENT:-$PLUGIN/agents/supervisor.md}"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
bhas() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }   # bhas <text> <literal>
# lines_with <file> <literal> — every line of <file> that contains <literal> (fixed string).
lines_with() { grep -F -- "$2" "$1" 2>/dev/null || true; }
# count_lines <text> — number of non-empty lines.
count_lines() { [ -z "$1" ] && echo 0 || printf '%s\n' "$1" | grep -c .; }
# section <file> <start ERE> <stop ERE> — from the start line up to (not incl.) the stop line.
section() { SA="$2" SB="$3" awk 'f && $0 ~ ENVIRON["SB"] { exit } $0 ~ ENVIRON["SA"] { f = 1 } f' "$1"; }

# The pinned needles. BATCH and COMPACT are the literals the brief's `## Pin mutations` rows delete.
BATCH='independent reads and searches'
TOGETHER='independent reads and searches together in one message'
DEPENDENT="a look-up that needs an earlier one's result runs after it"
NOREREAD='do not re-read a file unchanged since your last read of it in this task'
EDITED='a file you edited has changed, so re-read it when you need it again'
COMPACT='after a compaction'
READONCE="once at phase entry and again only after a compaction since that read, while \`SKILL.md\`'s per-iteration steps run every iteration"

for f in "$PR" "$CR" "$SHA" "$WK" "$SVC" "$SVA"; do [ -s "$f" ] || no "missing or empty: $f"; done

echo "PART 1 — batching + no-re-read rule in the look-up-heavy prompts"
# check_batch <label> <file> <scope text> — exactly one line of <file> carries BATCH, that line holds the
# whole rule, and it sits inside <scope text> (the section the rule belongs to).
check_batch() {
  local label="$1" file="$2" scope="$3" hits n line
  hits="$(lines_with "$file" "$BATCH")"; n="$(count_lines "$hits")"
  if [ "$n" -ne 1 ]; then no "$label: expected exactly one line with '$BATCH', found $n"; return 1; fi
  ok "$label: one line carries '$BATCH'"
  line="$hits"
  bhas "$line" "$TOGETHER" && ok "$label: issue them together in one message" || no "$label: missing '$TOGETHER'"
  bhas "$line" "$DEPENDENT" && ok "$label: a dependent look-up may run after the one it needs" \
    || no "$label: missing '$DEPENDENT'"
  bhas "$line" "$NOREREAD" && ok "$label: no re-read of an unchanged file" || no "$label: missing '$NOREREAD'"
  if [ -n "$scope" ] && bhas "$scope" "$line"; then ok "$label: rule sits in its section"
  else no "$label: rule is not inside its section"; fi
  LAST_LINE="$line"
}

LAST_LINE=""
check_batch "plan-reviewer" "$PR" "$(section "$PR" '^## Mission$' '^### Inputs$')"
bhas "$(section "$PR" '^## Mission$' '^### Inputs$')" 'You are read-only (Read, Glob, Grep).' \
  && ok "plan-reviewer: read-only contract kept" || no "plan-reviewer: read-only contract sentence missing"

LAST_LINE=""
check_batch "code-reviewer" "$CR" "$(section "$CR" '^### Critical Rules$' '^---$')"
case "$LAST_LINE" in "- **"*) ok "code-reviewer: rule is a Critical Rules bullet" ;;
  *) no "code-reviewer: rule is not a bullet" ;; esac
bhas "$(section "$CR" '^### Critical Rules$' '^---$')" '- **Read-only via Bash too:**' \
  && ok "code-reviewer: Read-only via Bash too bullet kept" || no "code-reviewer: Read-only via Bash too bullet missing"

LAST_LINE=""
FIXTASK="$(section "$SHA" 'You are fixing a feature branch before review passes\.' 'Emit FIX_RESULT block')"
check_batch "fix task" "$SHA" "$FIXTASK"
bhas "$LAST_LINE" "$EDITED" && ok "fix task: a file the fixer edited may be re-read" || no "fix task: missing '$EDITED'"
bhas "$FIXTASK" '1. Address each issue above.' && ok "fix task: Task list still starts at step 1" \
  || no "fix task: step 1 missing from the Task list"

LAST_LINE=""
WKSTEPS="$(section "$WK" '^### Steps 2–4: Explore, Plan, Implement$' '^### Step 5: Verify$')"
check_batch "worker" "$WK" "$WKSTEPS"
bhas "$LAST_LINE" "$EDITED" && ok "worker: a file the worker edited may be re-read" || no "worker: missing '$EDITED'"
bhas "$WKSTEPS" '**Working efficiently:**' && ok "worker: the rule sits in the Working efficiently block" \
  || no "worker: Working efficiently block missing from Steps 2–4"

echo "PART 2 — Phase 4.5 protocol read once (both Supervisor surfaces)"
# check_read_once <label> <file> — exactly one line carries COMPACT; it names the SKILL.md read, on-entry.md
# and the shared READONCE sentence.
check_read_once() {
  local label="$1" file="$2" hits n
  hits="$(lines_with "$file" "$COMPACT")"; n="$(count_lines "$hits")"
  if [ "$n" -ne 1 ]; then no "$label: expected exactly one line with '$COMPACT', found $n"; return; fi
  ok "$label: one line carries '$COMPACT'"
  bhas "$hits" "$READONCE" && ok "$label: states the shared read-once sentence" || no "$label: missing '$READONCE'"
  bhas "$hits" '/skills/self-heal-advisory/SKILL.md")`' \
    && ok "$label: the sentence governs the self-heal-advisory SKILL.md read" || no "$label: no SKILL.md Read on that line"
  bhas "$hits" '`on-entry.md`' && ok "$label: the sentence covers on-entry.md" || no "$label: on-entry.md not on that line"
}
check_read_once "commands/supervisor.md" "$SVC"
check_read_once "agents/supervisor.md" "$SVA"
bhas "$(lines_with "$SVA" "$COMPACT")" '**Protocol authority (read at phase entry):**' \
  && ok "agents/supervisor.md: the rule sits in the Phase 4.5 Protocol authority stanza" \
  || no "agents/supervisor.md: the rule is not in the Protocol authority stanza"
[ -z "$(lines_with "$SVC" 'self-heal-advisory/SKILL.md")` (every iteration)')" ] \
  && ok "commands/supervisor.md: the per-iteration read qualifier is gone" \
  || no "commands/supervisor.md: still reads SKILL.md (every iteration)"
[ -z "$(lines_with "$SHA" '| Phase 4.5 entry; used on every iteration |')" ] \
  && ok "SKILL.md file index: the used-on-every-iteration cell is gone" \
  || no "SKILL.md file index: still says used on every iteration"
bhas "$(lines_with "$SHA" '| `SKILL.md` (this file) |')" 'again only after a compaction' \
  && ok "SKILL.md file index: read once, again only after a compaction" \
  || no "SKILL.md file index: the SKILL.md row does not state the read-once rule"

if [ "${PIN_NO_MUTATION:-0}" != "1" ]; then
  echo "PART 3 — mutation control"
  W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
  cp "$PR" "$W/pr.md"; cp "$CR" "$W/cr.md"; cp "$SHA" "$W/sha.md"; cp "$WK" "$W/wk.md"; cp "$SVC" "$W/svc.md"
  cp "$SVA" "$W/sva.md"
  # child [<key> <mutant>] — re-run this test on the temp copies, one of them optionally replaced.
  child() {
    local pr="$W/pr.md" cr="$W/cr.md" sha="$W/sha.md" wk="$W/wk.md" svc="$W/svc.md" sva="$W/sva.md"
    case "${1:-}" in pr) pr="$2" ;; cr) cr="$2" ;; sha) sha="$2" ;; wk) wk="$2" ;; svc) svc="$2" ;; sva) sva="$2" ;; esac
    PIN_NO_MUTATION=1 PIN_PLAN_REVIEWER="$pr" PIN_CODE_REVIEWER="$cr" PIN_SELF_HEAL="$sha" PIN_WORKER="$wk" \
      PIN_SUPERVISOR_COMMAND="$svc" PIN_SUPERVISOR_AGENT="$sva" \
      bash "$HERE/test-lookup-batching-pins.sh" >/dev/null 2>&1
  }
  if child; then ok "positive control: unmutated temp copies pass"
  else no "positive control failed — mutation results would be meaningless"; fi
  # One row per `## Pin mutations` mutation: delete the ONE line holding the needle (fixed-string match).
  for row in "pr|$BATCH" "cr|$BATCH" "sha|$BATCH" "wk|$TOGETHER" "wk|$NOREREAD" "svc|$COMPACT" "sva|$COMPACT"; do
    key="${row%%|*}"; needle="${row#*|}"
    NEEDLE="$needle" awk 'index($0, ENVIRON["NEEDLE"]) == 0' "$W/$key.md" > "$W/$key-m.md"
    if [ ! -s "$W/$key-m.md" ]; then no "mutant $key is empty"; continue; fi
    if cmp -s "$W/$key-m.md" "$W/$key.md"; then no "mutant $key is identical to its original"; continue; fi
    if child "$key" "$W/$key-m.md"; then no "mutant $key (delete '$needle') survived"
    else ok "mutant $key (delete '$needle') is killed"; fi
  done
fi

echo
echo "test-lookup-batching-pins.sh: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
