#!/usr/bin/env bash
# test-pr-postmortem-append.sh — pr-postmortem-append.sh, the one writer of /pr-postmortem's trend line.
#   1. a gathered object + literal values ⇒ exactly one schema_version 1 line, ts in UTC Z form, plugin_version
#      read from this copy's manifest, repo/number/provenance off the gathered object, exit 0.
#   2. injection: a summary with quotes, $(…), backticks and a newline stays one JSON string; one line.
#   3. fail-safe, nothing written, exit 0: unavailable gather object, non-JSON stdin, --categories not an array,
#      --flow-stages not an object, a count that is not a whole number, an unknown argument, no --summary,
#      an unwritable .supervisor/, no jq on PATH.
#   4. append-only: a second call adds a second line, the first byte-identical.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUT="$HERE/pr-postmortem-append.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }
check() { if [ "$1" = 0 ]; then ok "$2"; else no "$2${3:+ — $3}"; fi; }
command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed"; exit 0; }
T="$(mktemp -d)"; trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
G='{"repo":"o/r","number":7,"agent_generated_guess":true,"review_rounds":2,"additions":3,"deletions":1,"changed_files":2,"pr_url":"https://github.com/o/r/pull/7","branch":"feat/x","changed_paths":["a.sh","b.sh"],"title":"t"}'
CATS='[{"round":1,"class":"plan_gap","self_heal_miss":false,"dismissed_then_raised":false,"approach_challenged":false,"flow_stage":"launch_pad","evidence":"spec gap"}]'
FLOW='{"launch_pad":1,"worker":0,"self_heal":0,"unknowable":0}'
VERSION="$(jq -r .version "$HERE/../.claude-plugin/plugin.json")"
F=.supervisor/postmortem/results.jsonl
# run <dir> <stdin> <args…> — sets OUT RC
# A here-string, never a pipe: the script can exit before it reads stdin, and under pipefail the writer's closed pipe
# would then be the case's exit code.
run() { local d="$1" in="$2"; shift 2; mkdir -p "$d"; OUT="$(cd "$d" && bash "$SUT" "$@" 2>&1 <<<"$in")"; RC=$?; }
args() { printf '%s\n' --categories "$CATS" --self-heal-misses 0 --approach-challenges 0 --flow-stages "$FLOW" --summary "${1:-one line}"; }
A=(); while IFS= read -r a; do A+=("$a"); done < <(args)

echo "== 1. one schema line =="
run "$T/d1" "$G" "${A[@]}"
L="$(cat "$T/d1/$F" 2>/dev/null)"
check $([ "$RC" = 0 ] && [ "$OUT" = "pr-postmortem: trend line appended (o/r#7)" ] && [ "$(wc -l <"$T/d1/$F" | tr -d ' ')" = 1 ] \
  && jq -e --arg v "$VERSION" '.schema_version == 1 and (.ts | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"))
     and .repo == "o/r" and .number == 7 and .review_rounds == 2 and .categories[0].class == "plan_gap"
     and .flow_stages.launch_pad == 1 and .self_heal_misses == 0 and .approach_challenges == 0 and .summary == "one line"
     and .plugin_version == $v and .pr_url == "https://github.com/o/r/pull/7" and .branch == "feat/x"
     and .changed_paths == ["a.sh","b.sh"] and .brief_path == null and .job_path == null and (has("title") | not)' <<<"$L" >/dev/null; echo $?) \
  "a gathered object ⇒ one schema_version 1 line with every field, exit 0" "rc=$RC out=$OUT line=$L"

echo "== 2. injection =="
EVIL="it's \"quoted\" \$(touch $T/pwned) \`id\`
second line"
A2=(); while IFS= read -r a; do A2+=("$a"); done < <(args x); A2[${#A2[@]}-1]="$EVIL"
run "$T/d2" "$G" "${A2[@]}"
check $([ "$RC" = 0 ] && [ "$(wc -l <"$T/d2/$F" | tr -d ' ')" = 1 ] && [ ! -e "$T/pwned" ] \
  && [ "$(jq -r .summary "$T/d2/$F")" = "$EVIL" ]; echo $?) "hostile summary text stays one JSON string on one line, nothing executed" "rc=$RC out=$OUT"

echo "== 3. fail-safe: nothing written, exit 0 =="
nowrite() { # <label> <dir> <expected out prefix>
  check $([ "$RC" = 0 ] && [ ! -e "$2/$F" ] && [ "${OUT#"$3"}" != "$OUT" ]; echo $?) "$1" "rc=$RC out=$OUT"
}
run "$T/d3a" '{"status":"unavailable","reason":"pr_inaccessible"}' "${A[@]}"
nowrite "an unavailable gather object ⇒ the unavailable line" "$T/d3a" "pr-postmortem: PR data unavailable (pr_inaccessible)"
run "$T/d3b" 'not json' "${A[@]}"
nowrite "non-JSON stdin ⇒ trend append failed" "$T/d3b" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3c" "$G" --categories '{"a":1}' --self-heal-misses 0 --approach-challenges 0 --flow-stages "$FLOW" --summary s
nowrite "--categories not an array ⇒ trend append failed" "$T/d3c" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3d" "$G" --categories "$CATS" --self-heal-misses 0 --approach-challenges 0 --flow-stages '[1]' --summary s
nowrite "--flow-stages not an object ⇒ trend append failed" "$T/d3d" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3e" "$G" --categories "$CATS" --self-heal-misses 1.5 --approach-challenges 0 --flow-stages "$FLOW" --summary s
nowrite "a count that is not a whole number ⇒ trend append failed" "$T/d3e" "pr-postmortem: trend append failed (best-effort)"
# A leading zero is not a JSON number: jq --argjson would refuse it after validation passed.
run "$T/d3e2" "$G" --categories "$CATS" --self-heal-misses 007 --approach-challenges 0 --flow-stages "$FLOW" --summary s
nowrite "--self-heal-misses with a leading zero ⇒ trend append failed" "$T/d3e2" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3e3" "$G" --categories "$CATS" --self-heal-misses 0 --approach-challenges 007 --flow-stages "$FLOW" --summary s
nowrite "--approach-challenges with a leading zero ⇒ trend append failed" "$T/d3e3" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3e4" "$G" --categories "$CATS" --self-heal-misses 0 --approach-challenges 10 --flow-stages "$FLOW" --summary s
check $([ "$RC" = 0 ] && jq -e '.self_heal_misses == 0 and .approach_challenges == 10' "$T/d3e4/$F" >/dev/null 2>&1; echo $?) \
  "a bare 0 and a multi-digit count are still accepted" "rc=$RC out=$OUT"
run "$T/d3f" "$G" "${A[@]}" --bogus 1
nowrite "an unknown argument ⇒ trend append failed" "$T/d3f" "pr-postmortem: trend append failed (best-effort)"
run "$T/d3g" "$G" --categories "$CATS" --self-heal-misses 0 --approach-challenges 0 --flow-stages "$FLOW"
nowrite "no --summary ⇒ trend append failed" "$T/d3g" "pr-postmortem: trend append failed (best-effort)"
mkdir -p "$T/d3h/.supervisor"; chmod a-w "$T/d3h/.supervisor"
run "$T/d3h" "$G" "${A[@]}"
nowrite "an unwritable .supervisor/ ⇒ trend append failed" "$T/d3h" "pr-postmortem: trend append failed (best-effort)"
chmod u+w "$T/d3h/.supervisor"
NOJQ="$T/nojq"; mkdir -p "$NOJQ"; for t in bash cat date dirname mkdir; do ln -s "$(command -v "$t")" "$NOJQ/$t"; done
mkdir -p "$T/d3i"; OUT="$(cd "$T/d3i" && PATH="$NOJQ" bash "$SUT" "${A[@]}" 2>&1 <<<"$G")"; RC=$?
nowrite "no jq on PATH ⇒ jq unavailable" "$T/d3i" "pr-postmortem: jq unavailable"

echo "== 4. append-only =="
cp "$T/d1/$F" "$T/first"
run "$T/d1" "$G" "${A[@]}"
check $([ "$RC" = 0 ] && [ "$(wc -l <"$T/d1/$F" | tr -d ' ')" = 2 ] && [ "$(head -n 1 "$T/d1/$F")" = "$(cat "$T/first")" ]; echo $?) \
  "a second call adds a second line; the first is unchanged" "rc=$RC"

echo
echo "test-pr-postmortem-append: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
