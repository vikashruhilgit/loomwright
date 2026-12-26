#!/usr/bin/env bash
# test-supervisor-preflight-base.sh — self-test for supervisor-next-step.sh's `preflight-route` step on landed commits
# the brief's own Base commit already contains (sn_preflight_in_base). Hermetic: one scratch repo + bare origin per
# case, a job brief naming a Base commit, driven through the real driver to the answer after the OVERLAP report.
#
# History per case: old (touches a.md) → base (the brief's Base commit, unless the case says otherwise) → late (touches
# b.md). main is at `late`.
#   (F) the false case: every overlap is a commit in the brief's base ⇒ preflight_clear, no question (lane L28's shape)
#   (R) a real overlap still asks: a commit that landed after the brief's base (lane L26's second question), an open PR,
#       a mix of the two, SUPERSEDED
#   (U) the unknown case still asks: no Base commit line, one that is not in this checkout, one the branch does not
#       contain, an unknown sha, a `#n` ref, a branch whose name reads like a sha, no `overlaps` list
#   (T) the text after a partial drop: the question, the saved record and the --non-interactive park name only what is
#       left, built from the remaining refs and paths; with nothing dropped the model's own words are used unchanged
#   (N) --non-interactive: the false case goes on, a real one still parks preflight_overlap_detected
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRIVER="$HERE/supervisor-next-step.sh"
command -v jq >/dev/null 2>&1 || { echo "test-supervisor-preflight-base: FATAL: jq required" >&2; exit 1; }

T="$(mktemp -d "${TMPDIR:-/tmp}/preflight-base-test.XXXXXX")"; T="$(cd "$T" && pwd -P)"
trap 'rm -rf "$T"' EXIT
unset LOOMWRIGHT_GH_BIN LOOMWRIGHT_HOST_MODE CLAUDE_PROJECT_DIR LOOMWRIGHT_PHASE_DIR SUPERVISOR_NEXT_STEP_FROM
export GIT_CONFIG_NOSYSTEM=1 HOME="$T/home"; mkdir -p "$HOME" "$T/bin"
git config --global user.email t@example.invalid; git config --global user.name t; git config --global init.defaultBranch main
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/true"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "{\\"schema_version\\":1,\\"status\\":\\"match\\",\\"items\\":[],\\"message\\":null}"\n' > "$T/bin/cfg"
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/bin/gh"
chmod +x "$T/bin/true" "$T/bin/cfg" "$T/bin/gh"
export PATH="$T/bin:$PATH" SUPERVISOR_NEXT_STEP_GUARD_CMD="$T/bin/true" SUPERVISOR_NEXT_STEP_CONFIG_CHECK_CMD="$T/bin/cfg"

pass=0; fail=0; n=0
check() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   $1"; else fail=$((fail + 1)); echo "FAIL $1"; echo "     got:  $2"; echo "     want: $3"; fi; }

# route <Base commit: base|none|gone|foreign> <classification> <overlaps JSON, with OLD/LATE/SIDE for the shas, or -> [driver flags…]
# prints what the driver does with the report: `clear`, `ask`, `park:<error>`, or the raw instruction
route() {
  local b="$1" c="$2" ov="$3" d r old base late side line rep out sid cit; shift 3
  n="$(ls -d "$T"/case.* 2>/dev/null | wc -l | tr -d ' ')"; d="$T/case.$n"; r="$d/repo"; sid="pf-base-$n"
  mkdir -p "$r"; git init -q --bare "$d/origin.git"
  ( cd "$r" && git init -q . && printf '.supervisor/\n' > .gitignore && git add -A && git commit -q -m seed \
      && echo a > a.md && git add -A && git commit -q -m 'old (#1)' && git tag old \
      && echo x > x.md && git add -A && git commit -q -m 'x (#2)' && git tag base \
      && echo b > b.md && git add -A && git commit -q -m 'late (#3)' && git tag late \
      && git checkout -q -b side base && echo s > a.md && git commit -q -am 'side' && git tag sidetip \
      && git checkout -q main && git remote add origin "$d/origin.git" && git push -q origin main ) >/dev/null 2>&1
  old="$(git -C "$r" rev-parse old)"; base="$(git -C "$r" rev-parse base)"; late="$(git -C "$r" rev-parse late)"; side="$(git -C "$r" rev-parse sidetip)"
  case "$b" in
    base) line="- **Base commit:** $base" ;;
    none) line="- **Mode:** brief with no base line" ;;
    gone) line="- **Base commit:** 0123456789012345678901234567890123456789" ;;
    foreign) line="- **Base commit:** $side" ;;
  esac
  mkdir -p "$r/.supervisor/jobs/pending" "$r/.supervisor/logs"
  printf '%s\n' '# Supervisor Job: base case' '' '## Environment' "$line" '' '## Acceptance Criteria' '- [ ] it works' '' \
    '## Subtask Structure' '' '| ID | Title | Files |' '|---|---|---|' '| 1 | one | a.md |' > "$r/.supervisor/jobs/pending/job.md"
  # a branch whose NAME is the abbreviated sha of a commit in the base, pointing at a commit that is not
  if [ "$ov" = FAKE ]; then
    git -C "$r" update-ref "refs/heads/${late:0:9}" "$old"; ov='[{"ref":"'"${late:0:9}"'","paths":["b.md"]}]'
  fi
  ov="${ov//OLD/${old:0:8}}"; ov="${ov//LATE/${late:0:8}}"; ov="${ov//BASE/$base}"
  cit="${CIT:-cited}"; cit="${cit//OLD/${old:0:8}}"
  if [ "$ov" = - ]; then rep="$(jq -cn --arg c "$c" --arg t "$cit" '{classification: $c, citations: $t, version: "1.0.0", base_tip: "abcdef1"}')"
  else rep="$(jq -cn --arg c "$c" --arg t "$cit" --argjson o "$ov" '{classification: $c, citations: $t, version: "1.0.0", base_tip: "abcdef1", overlaps: $o}')"; fi
  ( cd "$r" && bash "$DRIVER" --session-id "$sid" --job .supervisor/jobs/pending/job.md "$@" \
      && bash "$DRIVER" --session-id "$sid" --result '{"confirmed":true}' ) > "$d/pre.out" 2>"$d/err"
  tail -1 "$d/pre.out" | jq -e '.what == "preflight-sync"' >/dev/null 2>&1 || { echo "setup: $(tail -c 300 "$d/pre.out" "$d/err")"; return; }
  out="$( cd "$r" && bash "$DRIVER" --session-id "$sid" --result "$rep" 2>>"$d/err" )"
  printf '%s' "$out" > "$d/route.json"
  printf '%s' "$out" | jq -r 'if .do == "ask" and .gate == "SUP-OVERLAP" then "ask"
    elif .do == "park" then "park:" + (.error // "-")
    elif .what == "context-keeper" and (.ops[0] | test("decision: \"preflight_clear\"")) then "clear"
    else tojson end' 2>/dev/null || printf 'rc: %s' "$out"
}
# last — the newest case's directory; again <answer> — answer its question and print the next instruction
last() { ls -d "$T"/case.* | awk -F. '{ print $NF "\t" $0 }' | sort -n | tail -1 | cut -f2; }
again() { local d; d="$(last)"; ( cd "$d/repo" && bash "$DRIVER" --session-id "pf-base-${d##*.}" --result "$1" 2>>"$d/err" ); }
last_op() { jq -r '.ops[0]' "$(ls -td "$T"/case.*/route.json | head -1)" 2>/dev/null; }

one='[{"ref":"OLD","paths":["a.md"]}]'

# ---- (F) the false case --------------------------------------------------------------------------------------------
check "F1 every overlap is a commit the brief's base contains ⇒ clear, no question" "$(route base OVERLAP "$one")" "clear"
check "F1b the record names the commit and the base" \
  "$(last_op | grep -c "already in the brief's base .*: [0-9a-f]\{8\}: a.md")" "1"
check "F2 two of them, one the base commit itself (a full sha)" "$(route base OVERLAP '[{"ref":"OLD","paths":["a.md"]},{"ref":"BASE","paths":["x.md"]}]')" "clear"

# ---- (R) a real overlap --------------------------------------------------------------------------------------------
check "R1 a commit that landed after the brief's base ⇒ still asks" "$(route base OVERLAP '[{"ref":"LATE","paths":["b.md"]}]')" "ask"
check "R2 an open PR ⇒ still asks" "$(route base OVERLAP '[{"ref":"#41","paths":["a.md"]}]')" "ask"
check "R3 one commit in the base and one after it ⇒ still asks" "$(route base OVERLAP '[{"ref":"OLD","paths":["a.md"]},{"ref":"LATE","paths":["b.md"]}]')" "ask"
check "R4 one commit in the base and an open PR ⇒ still asks" "$(route base OVERLAP '[{"ref":"OLD","paths":["a.md"]},{"ref":"#41","paths":["a.md"]}]')" "ask"
check "R5 SUPERSEDED (the base already implements the work) ⇒ still asks" "$(route base SUPERSEDED "$one")" "ask"

# ---- (U) unknown ---------------------------------------------------------------------------------------------------
check "U1 the brief names no Base commit ⇒ still asks" "$(route none OVERLAP "$one")" "ask"
check "U2 its Base commit is not in this checkout ⇒ still asks" "$(route gone OVERLAP "$one")" "ask"
check "U3 the branch does not contain its Base commit ⇒ still asks" "$(route foreign OVERLAP "$one")" "ask"
check "U4 a sha this checkout does not have ⇒ still asks" "$(route base OVERLAP '[{"ref":"deadbee1","paths":["a.md"]}]')" "ask"
check "U5 a landed PR named only by number ⇒ still asks" "$(route base OVERLAP '[{"ref":"#1","paths":["a.md"]}]')" "ask"
check "U6 a branch named like the sha, pointing into the base ⇒ still asks" "$(route base OVERLAP FAKE)" "ask"
check "U7 no overlaps list, citations only ⇒ still asks" "$(route base OVERLAP -)" "ask"

# ---- (T) the text after a partial drop ------------------------------------------------------------------------------
# the model's citations describe both overlaps; the driver rules out OLD (in the brief's base) and keeps #41
mix='[{"ref":"OLD","paths":["a.md"]},{"ref":"#41","paths":["b.md","c.md"]}]'
CIT='OLD touched a.md; open PR #41 touches b.md and c.md'
check "T1 one commit in the base plus an open PR ⇒ asks" "$(route base OVERLAP "$mix")" "ask"
check "T1b the question names only what is left" "$(jq -r '.question' "$(last)/route.json")" \
  "Pre-flight sync classified this task OVERLAP: #41: b.md, c.md. Proceed anyway, revise the scope (checkpoint), or abort?"
check "T2 so does the saved record of the owner's answer" "$(again '{"answer":"proceed-anyway"}' | jq -r '.ops[0]')" \
  'Context-Keeper(operation: record_decision, phase: PRE_FLIGHT_SYNC, decision: "preflight_overlap_proceed", rationale: "#41: b.md, c.md")'
route base OVERLAP "$mix" >/dev/null; again '{"answer":"abort"}' >/dev/null
check "T3 and the abort park" "$(again '{"confirmed":true}' | jq -r '.error')" "preflight_overlap_detected: OVERLAP — #41: b.md, c.md"
check "T4 --non-interactive: still parks" "$(route base OVERLAP "$mix" --non-interactive)" "park:preflight_overlap_detected"
check "T4b its text names only what is left" \
  "$(jq -r '.message | [test("proceeds past it: #41: b\\.md, c\\.md\\. No worker spawned"), test("a\\.md")] | join("|")' "$(last)/route.json")" "true|false"
route base OVERLAP '[{"ref":"#40","paths":["a.md"]},{"ref":"#41","paths":["b.md","c.md"]}]' >/dev/null
check "T5 nothing dropped ⇒ the model's own words, unchanged" "$(jq -r '.question | contains("touched a.md; open PR #41 touches b.md and c.md. Proceed")' "$(last)/route.json")" "true"
unset CIT

# ---- (N) --non-interactive -----------------------------------------------------------------------------------------
check "N1 the false case goes on" "$(route base OVERLAP "$one" --non-interactive)" "clear"
check "N2 a real overlap still fails closed" "$(route base OVERLAP '[{"ref":"LATE","paths":["b.md"]}]' --non-interactive)" "park:preflight_overlap_detected"

echo "test-supervisor-preflight-base: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
