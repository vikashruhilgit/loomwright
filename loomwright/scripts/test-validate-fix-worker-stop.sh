#!/usr/bin/env bash
# test-validate-fix-worker-stop.sh — self-test for validate-fix-worker-stop.py, the `type: command`
# SubagentStop hook that refuses a review-heal drain fix worker's stop while its work is not on the PR.
#
# WHY (run automate-2026-12-09-005520, lane L1, PR #1130): the drain's fix worker made its one-line
# edit, moved its tests to the background, said "the background wait will report when they finish",
# and stopped. A stopped subagent is finished — nothing wakes it — so the edit stayed uncommitted and the
# lane lead waited for a push that could never come. This hook refuses that stop.
#
# LEGS
#   A  BLOCKS. A fix worker (its prompt carries the `loomwright-fix-worker:` marker line) stopping with an
#      unpushed commit, with an uncommitted edit, or with a background job it started still open is
#      refused with EXACTLY the documented command-hook shape `{"decision": "block", "reason": …}`
#      (no `ok` key — a command hook printing `ok` blocks nothing: fixtures/subagentstop-decision-shape-
#      probe.json probe A vs probe B). The reason names what is unfinished.
#   B  PASSES. The same worker after its push (HEAD on origin/<head_ref>, tree clean, every background job
#      closed by a completion notification or a stop) gets exactly `{}`.
#   C  FAILURE REPORTS STOP. A worker whose last message is a failure answer (`"pushed": false` with
#      push_failed / refold_refused, WRITE_SEAT_FAILED / WRITE_SEAT_TAMPERED) is allowed to stop with its
#      work unpushed — the lead handles the failure; the hook never traps it.
#   D  SCOPE. A general-purpose agent without the marker, a garbage payload, a missing transcript and a
#      checkout that is not a git repository all get `{}` (fail SAFE, always exit 0).
#   E  WIRING. hooks.json runs the hook on SubagentStop for the `general-purpose` matcher; the driver's
#      fix-worker spawn carries the marker line the hook keys on (same literal prefix in both files).
#
# EXIT: 0 on full pass, 1 on any failed assertion.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="$HERE/validate-fix-worker-stop.py"
HOOKS="$HERE/../hooks/hooks.json"
DRIVER="$HERE/review-heal-next-step.sh"
MARK_PREFIX='loomwright-fix-worker:'

pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass + 1)); }
no() { echo "FAIL: $1"; fail=$((fail + 1)); }

WORK="$(mktemp -d)" || { echo "FAIL: mktemp -d"; exit 1; }
trap 'rm -rf "$WORK"' EXIT
export HOME="$WORK/home"; mkdir -p "$HOME"
export GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

if [ ! -f "$V" ]; then
  no "validate-fix-worker-stop.py does not exist"
  echo "PASS: $pass FAIL: $fail"; exit 1
fi

# repo <name> — a bare origin + a clone on branch feature/x pushed once; sets R (the clone)
repo() {
  local o="$WORK/$1.git"
  R="$WORK/$1"
  git init -q --bare "$o"
  git init -q -b feature/x "$R"
  git -C "$R" remote add origin "$o"
  printf 'one\n' > "$R/doc.md"; git -C "$R" add doc.md; git -C "$R" commit -q -m one
  git -C "$R" push -q origin HEAD:feature/x
  git -C "$R" fetch -q origin
}
# transcript <file> <checkout> [extra JSONL lines…] — a fix worker's transcript: its first user message
# carries the marker line, then any extra lines
transcript() {
  local f="$1" co="$2"; shift 2
  jq -cn --arg p "$MARK_PREFIX pr=https://github.com/acme/widgets/pull/7 head_ref=feature/x checkout=$co
You are a review-heal fix worker. Address ONLY these findings." \
    '{type: "user", message: {role: "user", content: $p}}' > "$f"
  local l; for l in "$@"; do printf '%s\n' "$l" >> "$f"; done
}
# run <payload file> — sets OUT RC
run() { OUT="$(python3 "$V" < "$1" 2>/dev/null)"; RC=$?; }
payload() { # <file> <transcript> <cwd> <last message>
  jq -cn --arg t "$2" --arg c "$3" --arg m "$4" '{hook_event_name: "SubagentStop", agent_type: "general-purpose",
    agent_id: "a1", agent_transcript_path: $t, cwd: $c, last_assistant_message: $m, stop_hook_active: false}' > "$1"
}
is_block() { # stdout is exactly {decision: block, reason: <non-empty>} and no other key
  printf '%s' "$OUT" | jq -e 'type == "object" and (keys == ["decision", "reason"]) and .decision == "block"
    and (.reason | type == "string" and length > 0)' >/dev/null 2>&1
}
is_pass() { [ "$RC" = 0 ] && [ "$(printf '%s' "$OUT" | tr -d '[:space:]')" = "{}" ]; }

echo "A: a fix worker stopping with unfinished work is blocked (documented shape)"
repo a1; T="$WORK/a1.jsonl"; transcript "$T" "$R"
printf 'two\n' >> "$R/doc.md"; git -C "$R" commit -q -am two
payload "$WORK/p.json" "$T" "$R" "Fixed the doc line; tests pass."
run "$WORK/p.json"
if [ "$RC" = 0 ] && is_block && printf '%s' "$OUT" | jq -r .reason | grep -qi 'not pushed\|unpushed'; then
  ok "A1: an unpushed commit ⇒ {\"decision\": \"block\", …}, the reason names the unpushed work"
else no "A1: unpushed commit ⇒ rc $RC out $OUT"; fi
printf '%s' "$OUT" | jq -e 'has("ok") | not' >/dev/null 2>&1 && ok "A1: no \`ok\` key (the prompt-hook shape the runtime ignores)" \
  || no "A1: the block carries an ok key: $OUT"

repo a2; T="$WORK/a2.jsonl"; transcript "$T" "$R"
printf 'edit\n' >> "$R/doc.md"
payload "$WORK/p.json" "$T" "$R" "Three tests are still running, and the background wait will report when they finish."
run "$WORK/p.json"
if is_block && printf '%s' "$OUT" | jq -r .reason | grep -qi 'uncommitted'; then
  ok "A2: an uncommitted edit (the #1130 stop) ⇒ blocked, the reason names the uncommitted work"
else no "A2: uncommitted edit ⇒ rc $RC out $OUT"; fi

repo a3; T="$WORK/a3.jsonl"
BG_USE='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu1","name":"Bash","input":{"command":"bash test-x.sh","run_in_background":true}}]}}'
BG_RES='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu1","content":"Command running in background with ID: bggiat0by. Output is being written to: /tmp/x.output."}]}}'
MV_USE='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu2","name":"Bash","input":{"command":"bash test-y.sh","timeout":600000}}]}}'
MV_RES='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu2","content":"Command did not complete within its 600s timeout and was moved to the background (ID: bypt694in). Output is being written to: /tmp/y.output."}]}}'
transcript "$T" "$R" "$BG_USE" "$BG_RES" "$MV_USE" "$MV_RES"
payload "$WORK/p.json" "$T" "$R" "Waiting for the background tests."
run "$WORK/p.json"
if is_block && printf '%s' "$OUT" | jq -r .reason | grep -q 'bggiat0by' && printf '%s' "$OUT" | jq -r .reason | grep -q 'bypt694in'; then
  ok "A3: clean and pushed but two background jobs still open (run_in_background, moved past its timeout) ⇒ blocked, both ids named"
else no "A3: open background jobs ⇒ rc $RC out $OUT"; fi

repo a4; T="$WORK/a4.jsonl"
MON_USE='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu3","name":"Monitor","input":{"command":"tail -f x"}}]}}'
MON_RES='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu3","content":"Monitor started (ID: mon42ab). You will be notified."}]}}'
transcript "$T" "$R" "$MON_USE" "$MON_RES"
payload "$WORK/p.json" "$T" "$R" "Monitoring."
run "$WORK/p.json"
is_block && printf '%s' "$OUT" | jq -r .reason | grep -q 'mon42ab' && ok "A4: an open Monitor job ⇒ blocked" || no "A4: open Monitor ⇒ $OUT"

# a checkout path holding a space (`Application Support`) is read whole, not cut at the space
repo "sp ace"; T="$WORK/sp.jsonl"; transcript "$T" "$R"
printf 'edit\n' >> "$R/doc.md"
payload "$WORK/p.json" "$T" "$WORK" "Done."
run "$WORK/p.json"
is_block && printf '%s' "$OUT" | jq -r .reason | grep -qF "$R" && ok "A5: a checkout path with a space is read whole ⇒ its uncommitted edit blocks" \
  || no "A5: spaced checkout path ⇒ $OUT"

# a payload carrying only transcript_path (the key the hook docs guarantee) is still read
repo a6; T="$WORK/a6.jsonl"; transcript "$T" "$R"
printf 'edit\n' >> "$R/doc.md"
jq -cn --arg t "$T" --arg c "$R" '{agent_type: "general-purpose", transcript_path: $t, cwd: $c}' > "$WORK/p.json"
run "$WORK/p.json"
is_block && ok "A6: only transcript_path in the payload ⇒ still read, the uncommitted edit blocks" || no "A6: transcript_path fallback ⇒ $OUT"

echo "B: the same worker after its push passes"
repo b1; T="$WORK/b1.jsonl"; transcript "$T" "$R"
printf 'two\n' >> "$R/doc.md"; git -C "$R" commit -q -am two; git -C "$R" push -q origin HEAD:feature/x
payload "$WORK/p.json" "$T" "$R" '{"pushed": true, "pushed_sha": "abc1234", "self_review": "self_review: state — clean"}'
run "$WORK/p.json"
is_pass && ok "B1: pushed (HEAD on origin/feature/x), clean tree ⇒ exactly {}" || no "B1: pushed ⇒ rc $RC out $OUT"

repo b2; T="$WORK/b2.jsonl"
DONE_NOTE='{"type":"user","message":{"role":"user","content":"<task-notification>\n<task-id>bggiat0by</task-id>\n<status>completed</status>\n</task-notification>"}}'
STOP_USE='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"tu9","name":"TaskStop","input":{"task_id":"bypt694in"}}]}}'
transcript "$T" "$R" "$BG_USE" "$BG_RES" "$MV_USE" "$MV_RES" "$DONE_NOTE" "$STOP_USE"
payload "$WORK/p.json" "$T" "$R" "Pushed."
run "$WORK/p.json"
is_pass && ok "B2: every background job closed (a completed notification, a TaskStop) ⇒ {}" || no "B2: closed jobs ⇒ $OUT"

repo b3; T="$WORK/b3.jsonl"
MON_ERR='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu3","is_error":true,"content":"Tool permission request failed: AbortError: Stream closed"}]}}'
transcript "$T" "$R" "$MON_USE" "$MON_ERR"
payload "$WORK/p.json" "$T" "$R" "Pushed."
run "$WORK/p.json"
is_pass && ok "B3: a Monitor call that failed (the #1130 AbortError) opened no job ⇒ {}" || no "B3: failed Monitor ⇒ $OUT"

echo "C: a worker that reports failure may stop with its work unpushed"
for m in '{"pushed": false, "push_failed": "finalize_publish_guard: denied — children_unsettled"}' \
         '{"pushed": false, "refold_refused": "fragment_missing"}' \
         'WRITE_SEAT_FAILED: provider_unavailable — no seat' 'WRITE_SEAT_TAMPERED: HEAD moved'; do
  repo "c$((pass + fail))"; T="$WORK/c.jsonl"; transcript "$T" "$R" "$BG_USE" "$BG_RES"
  printf 'two\n' >> "$R/doc.md"; git -C "$R" commit -q -am two; printf 'dirty\n' >> "$R/doc.md"
  payload "$WORK/p.json" "$T" "$R" "The push was refused.
$m"
  run "$WORK/p.json"
  is_pass && ok "C: failure answer '${m:0:40}…' ⇒ {} (the lead handles it)" || no "C: failure answer '$m' ⇒ $OUT"
done

echo "D: scope and fail-safe"
repo d1; T="$WORK/d1.jsonl"
jq -cn '{type: "user", message: {role: "user", content: "Explore the repo and summarise it."}}' > "$T"
printf 'dirty\n' >> "$R/doc.md"
payload "$WORK/p.json" "$T" "$R" "Done."
run "$WORK/p.json"; is_pass && ok "D1: a general-purpose agent without the marker ⇒ {} (dirty tree ignored)" || no "D1: no marker ⇒ $OUT"
printf 'not json at all' > "$WORK/p.json"; run "$WORK/p.json"
is_pass && ok "D2: an unparseable payload ⇒ {} exit 0" || no "D2: garbage ⇒ rc $RC out $OUT"
payload "$WORK/p.json" "$WORK/missing.jsonl" "$R" "Done."; run "$WORK/p.json"
is_pass && ok "D3: a missing transcript ⇒ {}" || no "D3: missing transcript ⇒ $OUT"
mkdir -p "$WORK/notgit"; T="$WORK/d4.jsonl"; transcript "$T" "$WORK/notgit"
payload "$WORK/p.json" "$T" "$WORK/notgit" "Done."; run "$WORK/p.json"
is_pass && ok "D4: a checkout that is not a git repository ⇒ {}" || no "D4: not a repo ⇒ $OUT"

echo "E: wiring"
if jq -e '[.hooks.SubagentStop[] | select(.matcher == "general-purpose") | .hooks[].command
    | select(test("validate-fix-worker-stop\\.py"))] | length == 1' "$HOOKS" >/dev/null 2>&1; then
  ok "E1: hooks.json runs validate-fix-worker-stop.py on SubagentStop, matcher general-purpose"
else no "E1: hooks.json does not wire the hook on SubagentStop general-purpose"; fi
grep -qF "$MARK_PREFIX" "$V" && grep -qF "$MARK_PREFIX" "$DRIVER" \
  && ok "E2: the hook and the driver's fix-worker spawn share the marker prefix '$MARK_PREFIX'" \
  || no "E2: the marker prefix is not in both the hook and the driver"

echo "PASS: $pass FAIL: $fail"
[ "$fail" -eq 0 ]
