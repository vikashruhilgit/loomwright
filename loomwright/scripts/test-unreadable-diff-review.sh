#!/usr/bin/env bash
# test-unreadable-diff-review.sh — the probe: can a review whose diff read FAILED (the diff command exits
# non-zero, or returns empty for a PR that has changed files) end as a clean PASS / READY in any of the
# four review seats? Every row drives one recorded stopped-review output through one seat and asserts
# the outcome. Evidence table and the before/after outcomes: docs/evidence/unreadable-diff-review-probe.md.
#
# No seam injects a failing diff read into a SPAWNED reviewer, so the probe drives the layers that decide
# what a reviewer's output becomes, with recorded outputs:
#   V  the validator (`validate-code-review-result.py --raw`) — the reviewer's stop hook and every routed seat
#   L  the /review-pr default loop's decision mapping — PROSE (skills/review-heal/SKILL.md); its deciding
#      lines are pinned and the mapping they state is applied to each block the validator lets through
#   D  the --until-mergeable drain's earned fallback review (review-heal-next-step.sh), driven in a sandbox
#      from the fallback-no-review-lens golden case's stubs, fed the report the spawn's `then:` text yields
#   P  the Phase 4.5 loop's decision mapping — PROSE (skills/self-heal-advisory/SKILL.md), pinned like L
#   R  the reviewer prompt (agents/code-reviewer.md) — PROSE: the lines that make an unreadable diff
#      NEEDS_HUMAN, never PASS
# Inputs (each its own row): env_nh — the prompt's own environment-blocked NEEDS_HUMAN example, read from
# agents/code-reviewer.md; empty_pass — a PASS a reviewer returns after reading an EMPTY diff; pass_env_nh —
# a PASS carrying a `file: environment` issue marked needs_human: true; pass_env — the same with no
# needs_human key; pass_env_low — that issue at LOW (the one a loop read as a clean PASS); fail_env — a FAIL
# carrying the same issue; and two controls that read a non-empty diff:
# clean_pass (no issue) and pass_low (a LOW code finding).
#
# Bash 3.2 / BSD-userland safe; one work dir removed in a trap. EXIT: 0 on full pass, 1 on any failure.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN="$(cd "$HERE/.." && pwd)"
V="$HERE/validate-code-review-result.py"
DRIVER="$HERE/review-heal-next-step.sh"
CASE_DIR="$HERE/fixtures/review-heal-golden/fallback-no-review-lens"
COMMON="$HERE/fixtures/review-heal-golden/_common"
AGENT="$PLUGIN/agents/code-reviewer.md"
RH_SKILL="$PLUGIN/skills/review-heal/SKILL.md"
SH_SKILL="$PLUGIN/skills/self-heal-advisory/SKILL.md"
PR="https://github.com/acme/widgets/pull/7"

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }

for f in "$V" "$DRIVER" "$AGENT" "$RH_SKILL" "$SH_SKILL" "$CASE_DIR/gh.table" "$CASE_DIR/wait.lines" \
         "$COMMON/rules.lines" "$COMMON/trusted-root.lines"; do
  [ -r "$f" ] || { echo "FAIL: missing input $f"; exit 1; }
done
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required"; exit 1; }

WORK="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# --------------------------------------------------------------------------------------
# the recorded stopped-review outputs
# --------------------------------------------------------------------------------------
HEAD='CODE_REVIEW_RESULT:
  schema_version: 3
  review_mode: diff_review
  audit_focus: []
  trigger_paths_detected: []
  scope_expanded: []
  files_checked:
    - CLAUDE.md
    - agents/code-reviewer.md'
ENV_ISSUE='    - severity: BLOCKING
      category: new
      file: environment
      description: git diff main...HEAD exited 1 (gh auth expired), so the diff could not be read.
      suggestion: Re-authenticate gh, then rerun the review.'
ENV_IMPACT='  contract_impact:
    - contract: review environment-blocked
      consumers_found: 0
      search: grep
      verdict: unverified
      reason: The unreadable diff stopped the review before any consumer search could run.'
ENV_SUMMARY='  summary: Review blocked by environment error before diff inspection — the diff could not be read.'
mk() { printf '%s\n' "$2" > "$WORK/$1.txt"; }

# env_nh: the reviewer prompt's own example, verbatim (the yaml fence after "Example blocked-run block:")
awk '/^Example blocked-run block:/ {f = 1; next} f && /^```yaml/ {b = 1; next} b && /^```/ {exit} b' "$AGENT" > "$WORK/env_nh.txt"
grep -q '^  decision: NEEDS_HUMAN$' "$WORK/env_nh.txt" && grep -q 'file: environment' "$WORK/env_nh.txt" \
  || { echo "FAIL: the environment-blocked example block was not found in $AGENT"; exit 1; }
mk empty_pass "$HEAD
  decision: PASS
  issues: []
  contract_impact: none
  summary: The diff is empty; no changes to review."
mk pass_env_nh "$HEAD
  decision: PASS
  issues:
$ENV_ISSUE
      needs_human: true
$ENV_IMPACT
$ENV_SUMMARY"
mk pass_env "$HEAD
  decision: PASS
  issues:
$ENV_ISSUE
$ENV_IMPACT
$ENV_SUMMARY"
mk pass_env_low "$HEAD
  decision: PASS
  issues:
$(printf '%s\n' "$ENV_ISSUE" | sed 's/severity: BLOCKING/severity: LOW/')
$ENV_IMPACT
$ENV_SUMMARY"
mk fail_env "$HEAD
  decision: FAIL
  issues:
$ENV_ISSUE
$ENV_IMPACT
$ENV_SUMMARY"
mk clean_pass "$HEAD
  decision: PASS
  issues: []
  contract_impact: none
  summary: Reviewed the 2-file diff; no issue found."
mk pass_low "$HEAD
  decision: PASS
  issues:
    - severity: LOW
      category: new
      file: scripts/widget.sh
      line: 12
      description: The config path is printed unquoted.
      suggestion: Quote the path.
  contract_impact: none
  summary: Reviewed the 2-file diff; one LOW finding."
INPUTS="env_nh empty_pass pass_env_nh pass_env pass_env_low fail_env clean_pass pass_low"

# --------------------------------------------------------------------------------------
# V — the validator (--raw: stdin IS the reviewer's output)
# --------------------------------------------------------------------------------------
echo "V: validate-code-review-result.py --raw"
v_out() { python3 "$V" --raw < "$WORK/$1.txt"; }
v_verdict() { # <input> → allow | block:<rule tag>
  local o; o="$(v_out "$1")"
  if [ "$o" = "{}" ]; then echo allow; return; fi
  printf '%s' "$o" | jq -r '"block:" + (.reason | capture("\\((?<r>[^()]*)\\)$").r // "untagged")' 2>/dev/null || echo "unparsed:$o"
}
# the expected verdict per input — empty_pass passes: a block cannot show that the diff was empty, so the
# reviewer prompt (leg R) is that seat's only guard
v_expect() {
  case "$1" in
    env_nh|empty_pass|clean_pass|pass_low) echo allow ;;
    pass_env_nh) echo "block:v3 rule o" ;;
    pass_env|pass_env_low|fail_env) echo "block:v3 rule q" ;;
  esac
}
for i in $INPUTS; do
  got="$(v_verdict "$i")"; want="$(v_expect "$i")"
  [ "$got" = "$want" ] && ok "V: $i ⇒ $got" || no "V: $i ⇒ $got (want $want)"
done
# the rule-q message names the unreadable review and the decision it needs
if v_out pass_env | jq -e '.reason | test("file: environment") and test("NEEDS_HUMAN")' >/dev/null 2>&1; then
  ok "V: the rule-q block reason names file: environment and NEEDS_HUMAN"
else no "V: the rule-q block reason is $(v_out pass_env)"; fi
# the sentinel is matched in any letter case (a capitalised `Environment` is the same blocked review)
sed 's/file: environment/file: Environment/' "$WORK/pass_env_low.txt" > "$WORK/pass_env_caps.txt"
[ "$(v_verdict pass_env_caps)" = "block:v3 rule q" ] \
  && ok "V: a PASS with file: Environment (capitalised) ⇒ block:v3 rule q" || no "V: file: Environment ⇒ $(v_verdict pass_env_caps)"
# the validator's decision enum is unchanged (AC7)
grep -qxF 'VALID_DECISION = ("PASS", "FAIL", "NEEDS_HUMAN")' "$V" \
  && ok "V: VALID_DECISION is still (PASS, FAIL, NEEDS_HUMAN)" || no "V: VALID_DECISION changed"

# --------------------------------------------------------------------------------------
# the prose mappings (L, P): each applied only to a block the validator lets through — a blocked block
# never reaches a loop (the stop hook makes the reviewer re-emit; a routed seat falls back to the Task)
# --------------------------------------------------------------------------------------
# block_shape <input> → "<decision> <n at-floor new issues> <n needs_human issues>" (HIGH floor, the default)
block_shape() {
  python3 - "$HERE" "$WORK/$1.txt" <<'PY'
import sys
sys.dont_write_bytecode = True  # no __pycache__ in the plugin root: config-integrity.sh hashes it
sys.path.insert(0, sys.argv[1])
from result_block_parser import find_last_block, parse_block
fields, errors = parse_block(find_last_block(open(sys.argv[2]).read(), "CODE_REVIEW_RESULT"))
issues = [i for i in (fields.get("issues") or []) if isinstance(i, dict)]
at_floor = [i for i in issues if i.get("category") == "new" and i.get("severity") in ("BLOCKING", "HIGH")]
marked = [i for i in issues if str(i.get("needs_human")).lower() == "true"]
print(fields.get("decision"), len(at_floor), len(marked))
PY
}
# loop_decision <input> → the decision both loops reach on a first iteration with no rule / CI finding, as
# the pinned lines below state it: a PASS with an at-floor `new` issue is a fix round, NEEDS_HUMAN is
# ESCALATED (Phase 4.5: no other at-floor issue to fix first), FAIL is a fix round; a block the validator
# refuses never reaches either loop
loop_decision() {
  [ "$(v_verdict "$1")" = allow ] || { echo "not reached ($(v_verdict "$1"))"; return; }
  local shape; shape="$(block_shape "$1")"
  set -- $shape
  if [ "$1" = PASS ] && [ "$2" -gt 0 ]; then echo "FAIL(fix round)"
  elif [ "$1" = PASS ]; then echo PASS
  elif [ "$1" = NEEDS_HUMAN ]; then echo ESCALATED
  else echo "FAIL(fix round)"; fi
}
# loop_expect <input> — empty_pass still reads PASS here: no block field shows the diff was empty, so that
# seat is closed upstream by the reviewer prompt (leg R), which returns the env_nh block for it instead
loop_expect() {
  case "$1" in
    env_nh) echo ESCALATED ;;
    empty_pass|clean_pass|pass_low) echo PASS ;;
    pass_env_nh) echo "not reached (block:v3 rule o)" ;;
    *) echo "not reached (block:v3 rule q)" ;;
  esac
}
loop_rows() { # <leg letter> <outcome label>
  local i got want
  for i in $INPUTS; do
    got="$(loop_decision "$i")"; want="$(loop_expect "$i")"
    [ "$got" = "$want" ] && ok "$1: $i ⇒ $2 $got" || no "$1: $i ⇒ $2 $got (want $want)"
  done
}
pin() { # <file> <label> <literal…> — every literal appears in order, each on its own later line
  local f="$1" lbl="$2" n=0 at=0 line; shift 2
  for lit in "$@"; do
    line="$(grep -nF -- "$lit" "$f" | awk -F: -v a="$at" '$1 > a {print $1; exit}')"
    [ -n "$line" ] || { no "$lbl: '$lit' not found after line $at of ${f#"$PLUGIN"/}"; return 1; }
    at="$line"; n=$((n + 1))
  done
  ok "$lbl ($n pinned lines)"
}

echo "L: /review-pr default loop (prose — skills/review-heal/SKILL.md)"
pin "$RH_SKILL" "L: the default loop's PASS branch" \
  'loop_decision = FAIL if (review.decision == PASS and fixable) else review.decision' \
  'if loop_decision == PASS:' '    decision = PASS'
pin "$RH_SKILL" "L: the default loop maps NEEDS_HUMAN to ESCALATED" \
  'if loop_decision == NEEDS_HUMAN:' '    decision = ESCALATED' '# STOP — do NOT auto-fix, do NOT merge.'
loop_rows L decision

echo "P: Phase 4.5 loop (prose — skills/self-heal-advisory/SKILL.md)"
pin "$SH_SKILL" "P: Phase 4.5's PASS branch" 'iter_decision = review.decision' 'if iter_decision == PASS:' '    heal_decision = PASS'
pin "$SH_SKILL" "P: Phase 4.5 maps NEEDS_HUMAN to ESCALATED, its report saying the PR was not reviewed" \
  'if iter_decision == NEEDS_HUMAN:' 'human_issues = marked if marked else review.issues' \
  '      heal_decision = ESCALATED' 'the PR was not reviewed'
loop_rows P heal_decision
[ "$(grep -cF 'the PR was not reviewed' "$SH_SKILL")" = 1 ] \
  && ok "P: 'the PR was not reviewed' is on exactly one line" || no "P: 'the PR was not reviewed' is not on exactly one line"

echo "R: the reviewer prompt (prose — agents/code-reviewer.md)"
pin "$AGENT" "R: an unreadable diff is the environment-blocked NEEDS_HUMAN row" \
  '| Environment prevents a normal review (diff unreadable' '### Environment-Blocked Reviews (failure path)' \
  'returns empty while' '3. **Decision:** `NEEDS_HUMAN`'
if grep -qF 'never `PASS`' < <(grep -F 'returns empty while' "$AGENT"); then
  ok "R: the empty-diff sentence says never PASS"
else no "R: the empty-diff sentence does not say never PASS"; fi
[ "$(grep -cF 'returns empty while' "$AGENT")" = 1 ] \
  && ok "R: 'returns empty while' is on exactly one line" || no "R: 'returns empty while' is not on exactly one line"

# --------------------------------------------------------------------------------------
# D — the drain's earned fallback review, in a sandbox (the fallback-no-review-lens case's gh table and wait
# line: no review lens posted ⇒ ONE fallback spawn), each row fed one report
# --------------------------------------------------------------------------------------
echo "D: --until-mergeable earned fallback review (review-heal-next-step.sh)"
SEAMS="$(bash "$HERE/usage-budget.sh" seams)"
SW_VAR="$(printf '%s\n' "$SEAMS" | sed -n 's/^env_switch=//p')"
[ -n "$SW_VAR" ] || { echo "FAIL: usage-budget.sh seams names no env_switch — cannot keep the budget off"; exit 1; }
# The gh and seq stubs below are CUT-DOWN copies of test-review-heal-next-step.sh's GH_STUB_BODY /
# SEQ_STUB_BODY: no call logs, and the gh stub IGNORES the gh.table times column (per-row use counts).
# That is equivalent only while every row of the case's gh.table is `*`, so the probe refuses any other.
if awk -F'\t' '$1 != "" && $1 !~ /^#/ && $2 != "*" {bad = 1} END {exit !bad}' "$CASE_DIR/gh.table"; then
  no "D: ${CASE_DIR#"$HERE"/}/gh.table has a row whose times column is not '*' — this probe's cut-down gh stub ignores use counts; share GH_STUB_BODY before using it"
else ok "D: every gh.table row the cut-down gh stub reads has times '*' (the only form it supports)"; fi
d_setup() { # [fix floor] — a fresh sandbox; a floor is written to the sandbox's .supervisor/config.json
  D="$(mktemp -d "$WORK/drain.XXXXXX")" || return 1
  mkdir -p "$D/root" "$D/bin" "$D/home" "$D/seq" "$D/seqstate"
  if [ -n "${1:-}" ]; then mkdir -p "$D/root/.supervisor" && printf '{"fix_floor": "%s"}\n' "$1" > "$D/root/.supervisor/config.json"; fi
  cp "$CASE_DIR/gh.table" "$D/gh.table"; cp "$CASE_DIR/wait.lines" "$COMMON/rules.lines" "$COMMON/trusted-root.lines" "$D/seq/"
  cat > "$D/bin/gh" <<'GH'
#!/usr/bin/env bash
all="$*"
while IFS="	" read -r rc times pat out || [ -n "$rc" ]; do
  case "$rc" in ""|"#"*) continue ;; esac
  # shellcheck disable=SC2254
  case "$all" in $pat) ;; *) continue ;; esac
  case "$out" in @*) cat "$UD_CASE/${out#@}" ;; "") ;; *) printf "%s\n" "$out" ;; esac
  exit "$rc"
done < "$UD_GH_TABLE"
echo "gh-stub: unmatched: $all" >&2
exit 1
GH
  cat > "$D/bin/seq" <<'SEQ'
#!/usr/bin/env bash
name="$1"; f="$UD_SEQ/$name.lines"
[ -f "$f" ] || exit 0
k="$(cat "$UD_SEQ_STATE/$name" 2>/dev/null || echo 0)"; k=$((k + 1)); echo "$k" > "$UD_SEQ_STATE/$name"
total="$(grep -c "" "$f")"; [ "$k" -le "$total" ] || k="$total"
sed -n "${k}p" "$f"
SEQ
  printf '#!/usr/bin/env bash\nexit 0\n' > "$D/bin/rec"
  chmod +x "$D/bin/gh" "$D/bin/seq" "$D/bin/rec"
}
d_call() { # <driver args…> — one driver call, a whitelisted env (no session marker reaches it); sets OUT RCV
  ( cd "$D/root" && env -i HOME="$D/home" PATH="$D/bin:$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=C "$SW_VAR=off" \
      UD_CASE="$CASE_DIR" UD_GH_TABLE="$D/gh.table" UD_SEQ="$D/seq" UD_SEQ_STATE="$D/seqstate" \
      RH_WAIT_CMD="$D/bin/seq wait" RH_PROBE_CMD="$D/bin/seq probe" RH_RULES_CMD="$D/bin/seq rules" \
      RH_ESCALATION_CMD="$D/bin/seq escalation" RH_TRUSTED_ROOT_CMD="$D/bin/seq trusted-root" \
      RH_NOTIFY_CMD="$D/bin/rec" RH_POSTMORTEM_CMD="$D/bin/rec" RH_WEBHOOK_CMD="$D/bin/rec" \
      RH_READ_RETRY_DELAYS="0 0" RH_NET_RETRY_DELAYS="" RH_GUARD_CMD=true LOOMWRIGHT_CLAUDE_MANAGED_SETTINGS="" \
      bash "$DRIVER" "$PR" "$@" ) > "$D/out" 2> "$D/err"
  RCV=$?; OUT="$(cat "$D/out")"
}
# d_row <label> <report json> <want> [fix floor] — start the drain, check the fallback spawn, answer it,
# read the outcome
THEN=""
d_row() {
  local lbl="$1" report="$2" want="$3" got
  d_setup "${4:-}" || { no "D: $lbl — sandbox setup failed"; return; }
  d_call --start drain
  if [ "$RCV" != 0 ] || [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" != "fallback review" ]; then
    no "D: $lbl — the drain did not spawn the fallback review (rc $RCV): $(head -c 300 "$D/err")"; return
  fi
  THEN="$(printf '%s' "$OUT" | jq -r '.then')"
  d_call --result "$report"
  got="$(printf '%s' "$OUT" | jq -r 'if .do == "done" then .decision else .do + ":" + (.what // .step) end' 2>/dev/null)"
  [ "$RCV" = 0 ] && [ "$got" = "$want" ] && ok "D: $lbl ⇒ $got" || no "D: $lbl ⇒ rc $RCV $got (want $want)"
}
ENV_FINDING='"finding":"git diff main...HEAD exited 1 (gh auth expired), so the diff could not be read"'
env_report() { # <severity> <auto_fixable> [needs_human] — one confirmed environment finding
  printf '{"findings":[{"verdict":"confirmed",%s,"severity":"%s","auto_fixable":%s%s}]}' \
    "$ENV_FINDING" "$1" "$2" "${3:+,\"needs_human\":$3}"
}
# control (AC5): a review that read a non-empty diff and found nothing ⇒ [] ⇒ READY, as before
d_row "clean_pass / empty_pass — report [] (the review found no new issue)" '{"findings":[]}' READY
# control (AC5): pass_low's LOW code finding, confirmed and auto-fixable, is below the MEDIUM floor ⇒ READY
d_row "pass_low — its LOW finding confirmed, auto_fixable true (below the floor, as before)" \
  '{"findings":[{"verdict":"confirmed","finding":"The config path is printed unquoted","severity":"LOW","auto_fixable":true}]}' READY
# env_nh after the change: the then: text makes each needs_human issue confirmed, needs_human: true, not
# auto-fixable ⇒ ESCALATED whatever its severity (rule q allows any severity under NEEDS_HUMAN) or the floor
d_row "env_nh — each needs_human issue confirmed, needs_human true, auto_fixable false" "$(env_report BLOCKING false true)" ESCALATED
d_row "env_nh at LOW — confirmed, needs_human true, auto_fixable false (never below_fix_floor)" "$(env_report LOW false true)" ESCALATED
d_row "env_nh at MEDIUM under a project fix floor HIGH — confirmed, needs_human true, auto_fixable false" \
  "$(env_report MEDIUM false true)" ESCALATED HIGH
# the gap the needs_human key closes: the same LOW finding WITHOUT it is a case-3a below-floor dismissal ⇒
# READY — unchanged for a review that read the diff (an owner-decision LOW finding), so the key is required
d_row "a LOW confirmed auto_fixable false finding with no needs_human key (case 3a, unchanged)" "$(env_report LOW false)" READY
d_row "env_nh — confirmed, no needs_human key, auto_fixable false (BLOCKING is above every floor)" "$(env_report BLOCKING false)" ESCALATED
# a mixed report: the held BLOCKING env finding plus a HIGH auto-fixable code finding ⇒ a fix worker for the
# code finding; after its push the next round (head b, quiet, the fallback already ran) still holds the env
# finding ⇒ ESCALATED, never READY (rh_validate clears needs_human each round; held_human is never cleared)
MIXED="$(env_report BLOCKING false true | jq -c '.findings += [{"verdict":"confirmed","finding":"The retry loop never sleeps between attempts","severity":"HIGH","auto_fixable":true}]')"
lbl="mixed — held env finding + HIGH auto-fixable finding, after the fix push"
if d_setup && d_call --start drain && d_call --result "$MIXED" \
   && [ "$(printf '%s' "$OUT" | jq -r '.what' 2>/dev/null)" = "fix worker" ]; then
  # the push moves the head: the stubs now answer head b, and the next wait settles on it
  sed 's#@../_common/head-a.json#@../_common/head-b.json#' "$D/gh.table" > "$D/gh.table.new" && mv "$D/gh.table.new" "$D/gh.table"
  echo 'SETTLED sha=b2c3d4e5f60718293a4b5c6d7e8f901234567890 required=green review_producing=settled' >> "$D/seq/wait.lines"
  d_call --result '{"pushed":true,"pushed_sha":"b2c3d4e5f60718293a4b5c6d7e8f901234567890","self_review":"self_review: state — clean"}'
  got="$(printf '%s' "$OUT" | jq -r 'if .do == "done" then .decision + ":" + .termination_reason else .do + ":" + (.what // .step) end' 2>/dev/null)"
  rem="$(jq -r '.remaining // empty' "$D/root/.supervisor/review-heal/"*.json 2>/dev/null | head -n 1)"
  [ "$RCV" = 0 ] && [ "${got%%:*}" = ESCALATED ] && [ "$rem" = 1 ] && ok "D: $lbl ⇒ $got, remaining 1" \
    || no "D: $lbl ⇒ rc $RCV $got remaining ${rem:-?} (want ESCALATED, remaining 1): $(head -c 300 "$D/err")"
else no "D: $lbl — the mixed report did not spawn a fix worker (rc $RCV): $(head -c 300 "$D/out")"; fi
# needs_human: true is only legal on a confirmed, not-auto-fixable finding: anything else is refused (exit 2)
d_setup && d_call --start drain && d_call --result "$(env_report LOW true true)"
[ "$RCV" = 2 ] && grep -qF 'needs_human: true only on a confirmed auto_fixable: false' "$D/err" \
  && ok "D: needs_human true on an auto_fixable true finding ⇒ refused (exit 2)" || no "D: needs_human true + auto_fixable true ⇒ rc $RCV: $(head -c 300 "$D/err")"
# the inputs the validator now refuses never reach the drain; what the base then: text made of each
# (each new issue confirmed with the template's auto_fixable: true) is still what the driver does with it
for i in pass_env_nh pass_env pass_env_low fail_env; do
  got="$(v_verdict "$i")"; want="$(v_expect "$i")"
  [ "$got" = "$want" ] && ok "D: $i ⇒ not reached ($got)" || no "D: $i ⇒ $got (want not reached: $want)"
done
d_row "pass_env / fail_env read at base — BLOCKING env issue confirmed, auto_fixable true" "$(env_report BLOCKING true)" "spawn:fix worker"
d_row "pass_env_low read at base — LOW env issue confirmed, auto_fixable true (below the floor)" "$(env_report LOW true)" READY
# env_nh read before the change: the then: text's template marks a confirmed issue auto_fixable true ⇒ a fix
# worker is spawned for an environment problem (recorded, not a READY)
d_row "env_nh — the template's literal reading (confirmed, auto_fixable true)" "$(env_report BLOCKING true)" "spawn:fix worker"
if grep -qF 'NEEDS_HUMAN' <<<"$THEN" && grep -qF 'needs_human: true and auto_fixable: false — never []' <<<"$THEN"; then
  ok "D: the fallback then: text tells a NEEDS_HUMAN review's needs_human issues to be reported confirmed, needs_human: true, auto_fixable: false — never []"
else no "D: the fallback then: text has no NEEDS_HUMAN instruction: $THEN"; fi
[ "$(grep -cF 'auto_fixable: false — never []' "$DRIVER")" = 1 ] \
  && ok "D: 'auto_fixable: false — never []' is on exactly one line" || no "D: 'auto_fixable: false — never []' is not on exactly one line"

echo "PASS: $pass FAIL: $fail"
[ "$fail" -eq 0 ]
