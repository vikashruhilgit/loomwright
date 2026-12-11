#!/usr/bin/env bash
# test-token-ledger.sh — offline self-tests for emit-token-ledger.sh
#
# Guarantees:
#   - mktemp sandbox CWD (script resolves .supervisor/logs from $PWD)
#   - NEVER touches the real repo .supervisor/
#   - Every SUT invocation asserts exit 0 (fail-SAFE invariant)
#   - JSONL shape asserted with jq
#
# Cases:
#   1. proxy path — usage absent; transcript bytes recorded
#   2. empty stdin — no-op, no log file
#   3. missing session_id — no-op
#   4. usage-present (synthetic) — proxy:false + real usage fields
#   5. unreadable proxy paths — no-op
#   6. agent_transcript_path preferred over transcript_path
#   7. real repo .supervisor/logs untouched
#   8. active state.md session_id wins over CC uuid (+ cc_session_id retained)
#   9. completed state.md is ignored (stale) → falls back to CC uuid
#  10. ledger-only file under plugin sid (no session_end) is written to join path
#  11. top-level usage keys (no nested usage object) → proxy:false, fields copied
#  12. unrelated dict field with a usage sub-object stays proxy:true (scoped scan)
#  13. all-zero usage falls back to proxy; any non-zero field stays real usage
#  14. orientation_source: valid LOOMWRIGHT_ORIENTATION_SOURCE value emitted;
#      unset ⇒ field absent; invalid value ⇒ field absent (fail-safe omission)
#  15. shared_prefix: LOOMWRIGHT_SHARED_PREFIX=1 ⇒ shared_prefix:true emitted;
#      unset ⇒ field absent; any other value ⇒ field absent (fail-safe omission)
#  16. advisory_total: LOOMWRIGHT_ADVISORY_TOTAL_BYTES=<non-negative int> ⇒
#      advisory_total + advisory_total_kind:"context_bytes" emitted; unset ⇒ both
#      fields absent; a negative/float/non-numeric value ⇒ both fields absent
#      (fail-safe omission); event is still written in every case
#  17. RUN OWNERSHIP GATE (loom_log_owner): the log's FIRST line records who
#      opened the run, and only that session may join it —
#        17a owner matches ⇒ still joins the plugin session id
#        17b foreign session ⇒ lands in <foreign>.jsonl AND the owned log's
#            line COUNT is unchanged (asserted, not merely "a new file exists")
#        17c/d/e/f four degenerate inputs, each asserted separately: absent log,
#            empty log, unreadable log, first line with no cc_session_id — all
#            four ADOPT (the non-negotiable fail-safe direction)
#        17g a functionally-broken jq ⇒ exit 0 and ADOPT
#  18. agent identity: agent_type comes from the PAYLOAD ONLY —
#      18a a set LOOMWRIGHT_AGENT_TYPE is IGNORED (no env fallback: this emitter
#          runs under one matcher per shipped agent, so a matcher-derived identity would be a
#          fabrication for exactly the untyped population)
#      18b the payload value is emitted when present (control for 18a — the
#          field is not simply always absent)
#      18c the key is ABSENT (has("agent_type")==false — not "", not null) when
#          the payload carries none
#  19. ADJACENT-DUPLICATE GUARD —
#      19a two firings with byte-identical payloads leave the log at ONE line
#      19b CONTROL: two firings differing in one field leave TWO lines (the
#          guard cannot pass by suppressing everything)
#      19c a NON-adjacent repeat still appends (the guard compares only the
#          LAST line), so suppression is bounded to the consecutive case
#      19a/19c bound their firings inside ONE wall-clock second before
#          asserting: `ts` has second granularity, so a straddled pair is not
#          a byte-identical repeat at all. The precondition is retried under a
#          hard bound and reported as a named FAIL if unachievable.
#  20. agent_scope (WHICH THREAD, never WHICH ROLE) —
#      20a payload naming the session transcript ⇒ agent_scope:"main"
#      20b payload naming subagents/agent-<agent_id>.jsonl ⇒ "subagent"
#      20c a transcript path matching neither ⇒ key ABSENT (has()==false)
#      20d ANTI-VACUITY: an agent_transcript_path present but NOT matching
#          agent-<agent_id>.jsonl ⇒ ABSENT, never falling through to "main"
#          on the strength of transcript_path (an if/if instead of if/elif)
#      20e an AGENT transcript with no agent_id ⇒ ABSENT: that arm claims the
#          transcript belongs to THIS agent, unanswerable without an id
#      20f the SAME absence on the main arm still records "main" - that arm
#          compares the path against cc_session_id and needs no agent_id, so a
#          blanket "omitted when agent_id is absent" claim would be false
#  24. REAL USAGE FROM THE AGENT TRANSCRIPT (parallel-automate/24 F8) — the
#      payload carries no usage, the agent transcript does (repeated per
#      message.id with a GROWING output_tokens, as real transcripts are):
#      24a one id read 8, 8, 263 (stop_reason only on the last) counts 263
#          exactly once; an id with no final line counts the per-field MAX
#      24b the four TOP-LEVEL integer fields + usage_source:"transcript",
#          proxy:false, no proxy fields
#      24c read-token-ledger.sh sums it into a non-zero TOTAL
#      24d a resumed agent (same agent_id, transcript grown) counts only the
#          new ids at its next stop — earlier messages are not counted again
#      24e a repeat stop with no new message appends NOTHING (no double count,
#          no empty event)
#      24f an agent transcript with no usage lines still writes the proxy line
#      24g transcript_path alone (the main thread) is never summed — proxy line
#      24h non-numeric usage values count 0; malformed lines are skipped
#      24i the watermark is a POSITION: a transcript whose newest line has no
#          message.id still records one (the last id + the id-less lines after
#          it), so a resume counts neither the earlier ids nor that id-less line
#          again — and a transcript with NO id at all resumes by position too
#      24j N CONCURRENT firings of one transcript completion, each with a
#          DIFFERENT ts (so the byte-identity guard cannot collapse them), sum the
#          transcript exactly once in exactly one line — the watermark is read
#          inside the same critical section as the append — and leave no lock
#  27. the watermark lookup reads the log BACKWARDS from EOF in chunks and
#      stops at the first match — it must return exactly what the old forward
#      scan to EOF returned:
#      27a an equivalence harness runs the SUT's own last_counted_mark (lifted
#          out of the inline program with ast) against a verbatim copy of the
#          forward scan on fixtures with the match far from EOF behind many
#          other agents' lines, a line straddling the 64 KiB chunk boundary,
#          no trailing newline, malformed / CRLF / lone-\r / invalid-UTF-8 lines
#          interleaved, and the legacy shapes (id without usage_anon_after, a
#          position-less line that must not shadow an earlier mark, proxy
#          lines, an agent id that is a substring of another) — at the real
#          chunk size and at tiny ones that make every line straddle, plus a
#          seeded fuzz; 27b end to end, a watermark 3,000 foreign lines from
#          EOF still keeps a resume from recounting

# EXIT: 0 on full pass, 1 on any failed assertion.
# Style mirrors test-insights.sh / test-send-telemetry-core.sh.

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -u
set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SUT="$SCRIPT_DIR/emit-token-ledger.sh"
FIXDIR="$SCRIPT_DIR/token-ledger-fixtures"

if [ ! -f "$SUT" ]; then
  echo "FATAL  emit-token-ledger.sh not found: $SUT" >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "FATAL  python3 required" >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "FATAL  jq required to assert JSONL shape" >&2
  exit 1
fi

PASS_COUNT=0
FAIL_COUNT=0

ok() { echo "  ok: $1"; PASS_COUNT=$((PASS_COUNT + 1)); }
no() { echo "  FAIL: $1"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

assert_eq() {
  local label="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then ok "$label"; else no "$label  expected='$expected' actual='$actual'"; fi
}

# Snapshot real .supervisor/logs — must be untouched.
REAL_LOGS="$REPO_ROOT/.supervisor/logs"
snapshot_real() {
  if [ -d "$REAL_LOGS" ]; then
    find "$REAL_LOGS" -type f 2>/dev/null | sort | cksum
  else
    echo "logs:ABSENT"
  fi
}
REAL_BEFORE="$(snapshot_real)"

SANDBOX="$(mktemp -d 2>/dev/null)" || { echo "FATAL  mktemp failed" >&2; exit 1; }
cleanup() { rm -rf "$SANDBOX" 2>/dev/null || true; }
trap cleanup EXIT INT TERM

run_sut() {
  # Usage: run_sut <payload-file-or--> [stdin via file]
  # Echoes rc on last line as RC=<n>; stdout ignored (SUT is silent).
  # LOOMWRIGHT_ORIENTATION_SOURCE and LOOMWRIGHT_SHARED_PREFIX are scrubbed via
  # `env -u` so a dev-environment export can never flip the field-absent
  # assertions (cases 14b/15b and all pre-14 cases); case 14 sets the
  # orientation var explicitly via run_sut_env, case 15 the prefix var via
  # run_sut_sp.
  # LOOMWRIGHT_AGENT_TYPE is scrubbed here for the same reason as the three
  # vars above: cases 18a/18c assert the agent_type key is ABSENT, and a
  # developer export must not be able to make that assertion pass or fail for
  # the wrong reason. This is a SCRUB, never a default — case 18a sets the var
  # explicitly through run_sut_agent to prove the SUT IGNORES it.
  local payload="$1"
  local out rc
  if [ "$payload" = "--empty" ]; then
    out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES -u LOOMWRIGHT_AGENT_TYPE bash "$SUT" </dev/null 2>&1 )"
    rc=$?
  else
    out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES -u LOOMWRIGHT_AGENT_TYPE bash "$SUT" < "$payload" 2>&1 )"
    rc=$?
  fi
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

run_sut_env() {
  # Usage: run_sut_env <LOOMWRIGHT_ORIENTATION_SOURCE-value> <payload-file>
  # Same contract as run_sut, with the orientation env var set explicitly
  # (the shared-prefix + advisory-total vars stay scrubbed).
  local osrc="$1" payload="$2"
  local out rc
  out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES LOOMWRIGHT_ORIENTATION_SOURCE="$osrc" bash "$SUT" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

run_sut_sp() {
  # Usage: run_sut_sp <LOOMWRIGHT_SHARED_PREFIX-value> <payload-file>
  # Same contract as run_sut, with the shared-prefix env var set explicitly
  # (the orientation + advisory-total vars stay scrubbed).
  local spv="$1" payload="$2"
  local out rc
  out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES LOOMWRIGHT_SHARED_PREFIX="$spv" bash "$SUT" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

run_sut_agent() {
  # Usage: run_sut_agent <LOOMWRIGHT_AGENT_TYPE-value> <payload-file>
  # Same contract as run_sut, with the agent-type env var set EXPLICITLY by the
  # calling case (case 18a, which asserts the SUT IGNORES it). The other
  # advisory vars stay scrubbed.
  local atv="$1" payload="$2"
  local out rc
  out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES LOOMWRIGHT_AGENT_TYPE="$atv" bash "$SUT" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

run_sut_brokenjq() {
  # Usage: run_sut_brokenjq <payload-file>
  # Same contract as run_sut, but with a jq on PATH that is PRESENT and
  # EXECUTABLE and always fails — the case `command -v jq` cannot detect and the
  # reason the SUT probes jq functionally (AC-8).
  local payload="$1"
  local out rc
  out="$( cd "$SANDBOX" && PATH="$BROKEN_BIN:$PATH" env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES -u LOOMWRIGHT_AGENT_TYPE bash "$SUT" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

run_sut_at() {
  # Usage: run_sut_at <LOOMWRIGHT_ADVISORY_TOTAL_BYTES-value> <payload-file>
  # Same contract as run_sut, with the advisory-total env var set explicitly
  # (the orientation + shared-prefix vars stay scrubbed).
  local atv="$1" payload="$2"
  local out rc
  out="$( cd "$SANDBOX" && env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX LOOMWRIGHT_ADVISORY_TOTAL_BYTES="$atv" bash "$SUT" < "$payload" 2>&1 )"
  rc=$?
  printf '%s\n' "$out"
  printf 'RC=%s\n' "$rc"
}

echo "== 1. proxy path (usage absent → transcript_bytes) =="
PROXY_SID="fixture-token-ledger-proxy-001"
TRANSCRIPT="$SANDBOX/agent-transcript.jsonl"
# Deterministic 42-byte body (length asserted below).
printf 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' > "$TRANSCRIPT"   # 42 A's
EXPECTED_BYTES="$(wc -c < "$TRANSCRIPT" | tr -d '[:space:]')"
PAYLOAD1="$SANDBOX/proxy-payload.json"
jq --arg tp "$TRANSCRIPT" \
  '. + {agent_transcript_path: $tp, transcript_path: "/nonexistent/session.jsonl"}' \
  "$FIXDIR/proxy-base.json" > "$PAYLOAD1"

OUT1="$(run_sut "$PAYLOAD1")"
RC1="$(printf '%s\n' "$OUT1" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case1 exit 0" "0" "$RC1"
LOG1="$SANDBOX/.supervisor/logs/${PROXY_SID}.jsonl"
if [ -f "$LOG1" ]; then ok "case1 log file created"; else no "case1 log file missing"; fi
LINES1="$(wc -l < "$LOG1" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case1 exactly one JSONL line" "1" "$LINES1"
LINE1="$(head -1 "$LOG1")"
assert_eq "case1 event=token_ledger" "token_ledger" "$(printf '%s' "$LINE1" | jq -r '.event')"
assert_eq "case1 proxy=true" "true" "$(printf '%s' "$LINE1" | jq -r '.proxy')"
assert_eq "case1 token_proxy_kind" "transcript_bytes" "$(printf '%s' "$LINE1" | jq -r '.token_proxy_kind')"
assert_eq "case1 transcript_bytes" "$EXPECTED_BYTES" "$(printf '%s' "$LINE1" | jq -r '.token_proxy_transcript_bytes')"
assert_eq "case1 session_id" "$PROXY_SID" "$(printf '%s' "$LINE1" | jq -r '.session_id')"
assert_eq "case1 cc_session_id retained" "$PROXY_SID" "$(printf '%s' "$LINE1" | jq -r '.cc_session_id')"
assert_eq "case1 agent_type" "loomwright:code-reviewer" "$(printf '%s' "$LINE1" | jq -r '.agent_type')"
# ts must be ISO or omitted — never the literal "unknown"
TS1="$(printf '%s' "$LINE1" | jq -r '.ts // empty')"
case "$TS1" in
  ""|[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*) ok "case1 ts iso-or-absent" ;;
  *) no "case1 ts invalid: $TS1" ;;
esac
# Must NOT invent token counts or claim proxy is tokens.
if printf '%s' "$LINE1" | jq -e 'has("input_tokens") or has("output_tokens")' >/dev/null 2>&1; then
  no "case1 invented token count fields"
else
  ok "case1 no invented token counts"
fi
if printf '%s' "$LINE1" | jq -e 'has("graph_context_used")' >/dev/null 2>&1; then
  no "case1 emitted reserved graph_context_used"
else
  ok "case1 reserved graph_context_used absent"
fi

echo "== 2. empty stdin → no-op, exit 0 =="
# Fresh sid dir probe: no new file under a known name from empty input.
BEFORE_LS="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
OUT2="$(run_sut --empty)"
RC2="$(printf '%s\n' "$OUT2" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case2 exit 0" "0" "$RC2"
AFTER_LS="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
assert_eq "case2 no new log files" "$BEFORE_LS" "$AFTER_LS"

echo "== 3. missing session_id → no-op, exit 0 =="
BEFORE3="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
OUT3="$(run_sut "$FIXDIR/missing-session.json")"
RC3="$(printf '%s\n' "$OUT3" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case3 exit 0" "0" "$RC3"
AFTER3="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
assert_eq "case3 no new log files" "$BEFORE3" "$AFTER3"
# Also ensure no file named after empty/nosession appeared.
if ls "$SANDBOX/.supervisor/logs/"*nosession* >/dev/null 2>&1; then
  no "case3 wrote a nosession fallback file"
else
  ok "case3 no nosession fallback file"
fi

echo "== 4. usage-present (synthetic) → proxy:false + real fields =="
USAGE_SID="fixture-token-ledger-usage-001"
OUT4="$(run_sut "$FIXDIR/usage-present.json")"
RC4="$(printf '%s\n' "$OUT4" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case4 exit 0" "0" "$RC4"
LOG4="$SANDBOX/.supervisor/logs/${USAGE_SID}.jsonl"
if [ -f "$LOG4" ]; then ok "case4 log file created"; else no "case4 log file missing"; fi
LINE4="$(tail -1 "$LOG4")"
assert_eq "case4 event" "token_ledger" "$(printf '%s' "$LINE4" | jq -r '.event')"
assert_eq "case4 proxy=false" "false" "$(printf '%s' "$LINE4" | jq -r '.proxy')"
assert_eq "case4 usage.input_tokens" "1200" "$(printf '%s' "$LINE4" | jq -r '.usage.input_tokens')"
assert_eq "case4 usage.output_tokens" "340" "$(printf '%s' "$LINE4" | jq -r '.usage.output_tokens')"
# Proxy fields must be absent on the real-usage path.
if printf '%s' "$LINE4" | jq -e 'has("token_proxy_kind") or has("token_proxy_transcript_bytes")' >/dev/null 2>&1; then
  no "case4 leaked proxy fields onto usage-present path"
else
  ok "case4 no proxy fields on usage-present path"
fi

echo "== 5. unreadable proxy paths → no-op, exit 0 =="
PAYLOAD5="$SANDBOX/unreadable.json"
jq -n '{
  session_id: "fixture-token-ledger-unreadable-001",
  agent_type: "loomwright:supervisor-runner",
  agent_transcript_path: "/nonexistent/agent.jsonl",
  transcript_path: "/nonexistent/session.jsonl"
}' > "$PAYLOAD5"
BEFORE5="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
OUT5="$(run_sut "$PAYLOAD5")"
RC5="$(printf '%s\n' "$OUT5" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case5 exit 0" "0" "$RC5"
AFTER5="$(find "$SANDBOX/.supervisor/logs" -type f 2>/dev/null | sort | cksum)"
assert_eq "case5 no new log files" "$BEFORE5" "$AFTER5"
[ ! -f "$SANDBOX/.supervisor/logs/fixture-token-ledger-unreadable-001.jsonl" ] \
  && ok "case5 no log for unreadable sid" \
  || no "case5 unexpectedly wrote unreadable-sid log"

echo "== 6. agent_transcript_path preferred over transcript_path =="
PREF_SID="fixture-token-ledger-pref-001"
AGENT_T="$SANDBOX/pref-agent.jsonl"
SESS_T="$SANDBOX/pref-session.jsonl"
printf 'AAAA' > "$AGENT_T"          # 4 bytes — must win
printf 'BBBBBBBBBB' > "$SESS_T"     # 10 bytes — must lose
PAYLOAD6="$SANDBOX/pref.json"
jq -n --arg a "$AGENT_T" --arg s "$SESS_T" '{
  session_id: "fixture-token-ledger-pref-001",
  agent_type: "loomwright:supervisor-runner",
  agent_transcript_path: $a,
  transcript_path: $s
}' > "$PAYLOAD6"
OUT6="$(run_sut "$PAYLOAD6")"
RC6="$(printf '%s\n' "$OUT6" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case6 exit 0" "0" "$RC6"
LINE6="$(tail -1 "$SANDBOX/.supervisor/logs/${PREF_SID}.jsonl")"
assert_eq "case6 prefers agent transcript bytes (4)" "4" "$(printf '%s' "$LINE6" | jq -r '.token_proxy_transcript_bytes')"

echo "== 7. real repo .supervisor/logs untouched =="
REAL_AFTER="$(snapshot_real)"
assert_eq "real logs snapshot unchanged" "$REAL_BEFORE" "$REAL_AFTER"

echo "== 8. active state.md session_id wins over CC uuid =="
PLUGIN_SID="supervisor-fixture-active-001"
CC_UUID="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
mkdir -p "$SANDBOX/.supervisor"
cat > "$SANDBOX/.supervisor/state.md" <<EOF
## Session
- session_id: $PLUGIN_SID
- status: running
- phase: EXECUTE
- branch: feature/token-ledger
EOF
TRANSCRIPT8="$SANDBOX/state-join-transcript.jsonl"
printf 'CCCCCCCC' > "$TRANSCRIPT8"   # 8 bytes
PAYLOAD8="$SANDBOX/state-join.json"
jq -n --arg tp "$TRANSCRIPT8" --arg cc "$CC_UUID" '{
  session_id: $cc,
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD8"
OUT8="$(run_sut "$PAYLOAD8")"
RC8="$(printf '%s\n' "$OUT8" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case8 exit 0" "0" "$RC8"
# Must write under the PLUGIN sid, not the CC uuid.
if [ -f "$SANDBOX/.supervisor/logs/${PLUGIN_SID}.jsonl" ]; then
  ok "case8 wrote plugin-sid log (join path)"
else
  no "case8 missing plugin-sid log"
fi
if [ -f "$SANDBOX/.supervisor/logs/${CC_UUID}.jsonl" ]; then
  no "case8 incorrectly wrote CC-uuid log"
else
  ok "case8 no CC-uuid log file"
fi
LINE8="$(tail -1 "$SANDBOX/.supervisor/logs/${PLUGIN_SID}.jsonl")"
assert_eq "case8 session_id=plugin" "$PLUGIN_SID" "$(printf '%s' "$LINE8" | jq -r '.session_id')"
assert_eq "case8 cc_session_id=uuid" "$CC_UUID" "$(printf '%s' "$LINE8" | jq -r '.cc_session_id')"
assert_eq "case8 proxy bytes" "8" "$(printf '%s' "$LINE8" | jq -r '.token_proxy_transcript_bytes')"

echo "== 9. completed state.md is ignored (stale) → CC uuid fallback =="
# Overwrite state.md as completed — must NOT join to that finished run.
cat > "$SANDBOX/.supervisor/state.md" <<EOF
## Session
- session_id: supervisor-fixture-stale-completed
- status: completed
- phase: FINALIZE
- branch: feature/old
EOF
STALE_CC="bbbbbbbb-cccc-dddd-eeee-ffffffffffff"
TRANSCRIPT9="$SANDBOX/stale-transcript.jsonl"
printf 'DDDDDD' > "$TRANSCRIPT9"   # 6 bytes
PAYLOAD9="$SANDBOX/stale.json"
jq -n --arg tp "$TRANSCRIPT9" --arg cc "$STALE_CC" '{
  session_id: $cc,
  agent_type: "loomwright:supervisor-runner",
  agent_transcript_path: $tp
}' > "$PAYLOAD9"
OUT9="$(run_sut "$PAYLOAD9")"
RC9="$(printf '%s\n' "$OUT9" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case9 exit 0" "0" "$RC9"
if [ -f "$SANDBOX/.supervisor/logs/${STALE_CC}.jsonl" ]; then
  ok "case9 wrote CC-uuid log (stale state ignored)"
else
  no "case9 missing CC-uuid fallback log"
fi
if [ -f "$SANDBOX/.supervisor/logs/supervisor-fixture-stale-completed.jsonl" ]; then
  no "case9 polluted completed session log"
else
  ok "case9 did not write to completed session log"
fi
LINE9="$(tail -1 "$SANDBOX/.supervisor/logs/${STALE_CC}.jsonl")"
assert_eq "case9 session_id=cc" "$STALE_CC" "$(printf '%s' "$LINE9" | jq -r '.session_id')"
assert_eq "case9 cc_session_id=cc" "$STALE_CC" "$(printf '%s' "$LINE9" | jq -r '.cc_session_id')"

echo "== 10. ledger-only file under plugin sid (join path ready for session_end) =="
# Re-activate state.md and confirm a ledger-only JSONL (no session_end) lands
# on the plugin sid path — the file job 04 / insights will later join against.
rm -f "$SANDBOX/.supervisor/logs/${PLUGIN_SID}.jsonl"
cat > "$SANDBOX/.supervisor/state.md" <<EOF
## Session
- session_id: $PLUGIN_SID
- status: running
- phase: EXECUTE
- branch: feature/token-ledger
EOF
TRANSCRIPT10="$SANDBOX/ledger-only.jsonl"
printf 'EEEEEEEEEE' > "$TRANSCRIPT10"   # 10 bytes
PAYLOAD10="$SANDBOX/ledger-only-payload.json"
jq -n --arg tp "$TRANSCRIPT10" --arg cc "cccccccc-dddd-eeee-ffff-000000000000" '{
  session_id: $cc,
  agent_type: "loomwright:supervisor-runner",
  agent_transcript_path: $tp
}' > "$PAYLOAD10"
OUT10="$(run_sut "$PAYLOAD10")"
RC10="$(printf '%s\n' "$OUT10" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case10 exit 0" "0" "$RC10"
LOG10="$SANDBOX/.supervisor/logs/${PLUGIN_SID}.jsonl"
if [ -f "$LOG10" ]; then ok "case10 ledger-only plugin-sid file exists"; else no "case10 ledger-only file missing"; fi
# Confirm the file has token_ledger and NO session_end (ledger-only).
EVENTS10="$(jq -r '.event' "$LOG10" 2>/dev/null | sort -u | tr '\n' ',')"
assert_eq "case10 only token_ledger event" "token_ledger," "$EVENTS10"
if jq -e 'select(.event=="session_end")' "$LOG10" >/dev/null 2>&1; then
  no "case10 unexpectedly contains session_end"
else
  ok "case10 ledger-only (no session_end) — join path ready"
fi

echo "== 11. top-level usage keys (no nested usage object) → proxy:false, fields copied =="
# Deactivate the sandbox state.md so the CC uuid join path is exercised.
rm -f "$SANDBOX/.supervisor/state.md" 2>/dev/null || true
USAGE_TOP_SID="fixture-token-ledger-usage-top-001"
OUT11="$(run_sut "$FIXDIR/usage-top-level.json")"
RC11="$(printf '%s\n' "$OUT11" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case11 exit 0" "0" "$RC11"
LOG11="$SANDBOX/.supervisor/logs/${USAGE_TOP_SID}.jsonl"
if [ -f "$LOG11" ]; then ok "case11 log file created"; else no "case11 log file missing"; fi
LINE11="$(tail -1 "$LOG11" 2>/dev/null)"
assert_eq "case11 event" "token_ledger" "$(printf '%s' "$LINE11" | jq -r '.event')"
assert_eq "case11 proxy=false" "false" "$(printf '%s' "$LINE11" | jq -r '.proxy')"
assert_eq "case11 top-level input_tokens copied" "900" "$(printf '%s' "$LINE11" | jq -r '.input_tokens')"
assert_eq "case11 top-level output_tokens copied" "210" "$(printf '%s' "$LINE11" | jq -r '.output_tokens')"
# Numeric-zero must be preserved, not dropped (cache_read_input_tokens: 0).
assert_eq "case11 zero cache_read preserved" "0" "$(printf '%s' "$LINE11" | jq -r '.cache_read_input_tokens')"
# No nested usage object and no proxy fields on this path.
if printf '%s' "$LINE11" | jq -e 'has("usage") or has("token_proxy_kind") or has("token_proxy_transcript_bytes")' >/dev/null 2>&1; then
  no "case11 leaked usage object or proxy fields onto top-level-usage path"
else
  ok "case11 no usage object / proxy fields on top-level-usage path"
fi

echo "== 12. unrelated dict field with usage sub-object does NOT flip to real-usage =="
TRANSCRIPT12="$SANDBOX/agent-transcript-12.jsonl"
printf 'FFFFFFFFFFFF' > "$TRANSCRIPT12"   # 12 bytes
PAYLOAD12="$SANDBOX/unrelated-usage-payload.json"
jq -n --arg tp "$TRANSCRIPT12" '{
  session_id: "fixture-token-ledger-unrelated-001",
  agent_type: "loomwright:supervisor-runner",
  agent_transcript_path: $tp,
  some_random_field: { usage: { widgets: 7 } }
}' > "$PAYLOAD12"
OUT12="$(run_sut "$PAYLOAD12")"
RC12="$(printf '%s\n' "$OUT12" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case12 exit 0" "0" "$RC12"
LOG12="$SANDBOX/.supervisor/logs/fixture-token-ledger-unrelated-001.jsonl"
LINE12="$(tail -1 "$LOG12" 2>/dev/null)"
assert_eq "case12 stays proxy:true despite unrelated usage sub-object" "true" "$(printf '%s' "$LINE12" | jq -r '.proxy')"
assert_eq "case12 transcript bytes recorded" "12" "$(printf '%s' "$LINE12" | jq -r '.token_proxy_transcript_bytes')"

echo "== 13. all-zero usage payload falls back to transcript-byte proxy =="
TRANSCRIPT13="$SANDBOX/agent-transcript-13.jsonl"
printf 'GGGGGGGG' > "$TRANSCRIPT13"   # 8 bytes
PAYLOAD13="$SANDBOX/all-zero-usage-payload.json"
jq -n --arg tp "$TRANSCRIPT13" '{
  session_id: "fixture-token-ledger-allzero-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp,
  input_tokens: 0,
  output_tokens: 0,
  usage: { input_tokens: 0, output_tokens: 0 }
}' > "$PAYLOAD13"
OUT13="$(run_sut "$PAYLOAD13")"
RC13="$(printf '%s\n' "$OUT13" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case13 exit 0" "0" "$RC13"
LOG13="$SANDBOX/.supervisor/logs/fixture-token-ledger-allzero-001.jsonl"
LINE13="$(tail -1 "$LOG13" 2>/dev/null)"
assert_eq "case13 all-zero usage → proxy:true" "true" "$(printf '%s' "$LINE13" | jq -r '.proxy')"
assert_eq "case13 transcript bytes recorded" "8" "$(printf '%s' "$LINE13" | jq -r '.token_proxy_transcript_bytes')"
# Mixed case: any non-zero usage field must still be treated as real usage.
PAYLOAD13B="$SANDBOX/mixed-zero-usage-payload.json"
jq -n --arg tp "$TRANSCRIPT13" '{
  session_id: "fixture-token-ledger-mixedzero-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp,
  usage: { input_tokens: 0, output_tokens: 5 }
}' > "$PAYLOAD13B"
OUT13B="$(run_sut "$PAYLOAD13B")"
LINE13B="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-mixedzero-001.jsonl" 2>/dev/null)"
assert_eq "case13b mixed-zero usage stays proxy:false" "false" "$(printf '%s' "$LINE13B" | jq -r '.proxy')"
assert_eq "case13b zero field preserved inside usage" "0" "$(printf '%s' "$LINE13B" | jq -r '.usage.input_tokens')"

echo "== 14. orientation_source — valid emitted / unset absent / invalid absent =="
TRANSCRIPT14="$SANDBOX/agent-transcript-14.jsonl"
printf 'HHHHHH' > "$TRANSCRIPT14"   # 6 bytes
# 14a: valid value ("memos") → field present with that exact value.
PAYLOAD14A="$SANDBOX/orientation-valid-payload.json"
jq -n --arg tp "$TRANSCRIPT14" '{
  session_id: "fixture-token-ledger-orientation-valid-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD14A"
OUT14A="$(run_sut_env memos "$PAYLOAD14A")"
RC14A="$(printf '%s\n' "$OUT14A" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case14a exit 0" "0" "$RC14A"
LINE14A="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-orientation-valid-001.jsonl" 2>/dev/null)"
assert_eq "case14a orientation_source=memos" "memos" "$(printf '%s' "$LINE14A" | jq -r '.orientation_source')"
# Also prove a second enum value round-trips (repo_map — underscore, not hyphen).
PAYLOAD14A2="$SANDBOX/orientation-valid2-payload.json"
jq -n --arg tp "$TRANSCRIPT14" '{
  session_id: "fixture-token-ledger-orientation-valid-002",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD14A2"
OUT14A2="$(run_sut_env repo_map "$PAYLOAD14A2")"
LINE14A2="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-orientation-valid-002.jsonl" 2>/dev/null)"
assert_eq "case14a2 orientation_source=repo_map" "repo_map" "$(printf '%s' "$LINE14A2" | jq -r '.orientation_source')"
# 14b: unset → field absent (run_sut scrubs the env var).
PAYLOAD14B="$SANDBOX/orientation-unset-payload.json"
jq -n --arg tp "$TRANSCRIPT14" '{
  session_id: "fixture-token-ledger-orientation-unset-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD14B"
OUT14B="$(run_sut "$PAYLOAD14B")"
RC14B="$(printf '%s\n' "$OUT14B" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case14b exit 0" "0" "$RC14B"
LINE14B="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-orientation-unset-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE14B" | jq -e 'has("orientation_source")' >/dev/null 2>&1; then
  no "case14b orientation_source present despite unset env"
else
  ok "case14b orientation_source absent when env unset"
fi
# 14c: invalid value → field absent (fail-safe omission, exit still 0).
PAYLOAD14C="$SANDBOX/orientation-invalid-payload.json"
jq -n --arg tp "$TRANSCRIPT14" '{
  session_id: "fixture-token-ledger-orientation-invalid-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD14C"
OUT14C="$(run_sut_env "bogus-source" "$PAYLOAD14C")"
RC14C="$(printf '%s\n' "$OUT14C" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case14c exit 0" "0" "$RC14C"
LINE14C="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-orientation-invalid-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE14C" | jq -e 'has("orientation_source")' >/dev/null 2>&1; then
  no "case14c orientation_source present despite invalid value"
else
  ok "case14c orientation_source absent on invalid value"
fi
# The line itself must still be written (invalid attribution never drops the event).
assert_eq "case14c event still written" "token_ledger" "$(printf '%s' "$LINE14C" | jq -r '.event')"
# Empty-string value behaves like unset.
PAYLOAD14D="$SANDBOX/orientation-empty-payload.json"
jq -n --arg tp "$TRANSCRIPT14" '{
  session_id: "fixture-token-ledger-orientation-empty-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD14D"
OUT14D="$(run_sut_env "" "$PAYLOAD14D")"
LINE14D="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-orientation-empty-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE14D" | jq -e 'has("orientation_source")' >/dev/null 2>&1; then
  no "case14d orientation_source present despite empty-string value"
else
  ok "case14d orientation_source absent on empty-string value"
fi

echo "== 15. shared_prefix — =1 emitted / unset absent / other value absent =="
TRANSCRIPT15="$SANDBOX/agent-transcript-15.jsonl"
printf 'IIIIII' > "$TRANSCRIPT15"   # 6 bytes
# 15a: LOOMWRIGHT_SHARED_PREFIX=1 → shared_prefix:true present (JSON boolean).
PAYLOAD15A="$SANDBOX/shared-prefix-on-payload.json"
jq -n --arg tp "$TRANSCRIPT15" '{
  session_id: "fixture-token-ledger-sharedprefix-on-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD15A"
OUT15A="$(run_sut_sp "1" "$PAYLOAD15A")"
RC15A="$(printf '%s\n' "$OUT15A" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case15a exit 0" "0" "$RC15A"
LINE15A="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-sharedprefix-on-001.jsonl" 2>/dev/null)"
assert_eq "case15a shared_prefix=true" "true" "$(printf '%s' "$LINE15A" | jq -r '.shared_prefix')"
# Must be the JSON boolean true, not the string "true".
if printf '%s' "$LINE15A" | jq -e '.shared_prefix == true' >/dev/null 2>&1; then
  ok "case15a shared_prefix is JSON boolean true"
else
  no "case15a shared_prefix is not the JSON boolean true"
fi
# 15b: unset → field absent (run_sut scrubs the env var).
PAYLOAD15B="$SANDBOX/shared-prefix-unset-payload.json"
jq -n --arg tp "$TRANSCRIPT15" '{
  session_id: "fixture-token-ledger-sharedprefix-unset-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD15B"
OUT15B="$(run_sut "$PAYLOAD15B")"
RC15B="$(printf '%s\n' "$OUT15B" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case15b exit 0" "0" "$RC15B"
LINE15B="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-sharedprefix-unset-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE15B" | jq -e 'has("shared_prefix")' >/dev/null 2>&1; then
  no "case15b shared_prefix present despite unset env"
else
  ok "case15b shared_prefix absent when env unset"
fi
# 15c: any other value ("0", "true", empty) → field absent, event still written.
for spv in "0" "true" ""; do
  SPSLUG="$(printf '%s' "$spv" | tr -cd 'a-z0-9')"
  SPSID="fixture-token-ledger-sharedprefix-off-${SPSLUG:-empty}-001"
  PAYLOAD15C="$SANDBOX/shared-prefix-off-${SPSLUG:-empty}-payload.json"
  jq -n --arg tp "$TRANSCRIPT15" --arg sid "$SPSID" '{
    session_id: $sid,
    agent_type: "loomwright:code-reviewer",
    agent_transcript_path: $tp
  }' > "$PAYLOAD15C"
  OUT15C="$(run_sut_sp "$spv" "$PAYLOAD15C")"
  RC15C="$(printf '%s\n' "$OUT15C" | grep '^RC=' | tail -1 | cut -d= -f2)"
  assert_eq "case15c(${spv:-empty}) exit 0" "0" "$RC15C"
  LINE15C="$(tail -1 "$SANDBOX/.supervisor/logs/${SPSID}.jsonl" 2>/dev/null)"
  if printf '%s' "$LINE15C" | jq -e 'has("shared_prefix")' >/dev/null 2>&1; then
    no "case15c(${spv:-empty}) shared_prefix present despite non-1 value"
  else
    ok "case15c(${spv:-empty}) shared_prefix absent on non-1 value"
  fi
  # The line itself must still be written (marker never drops the event).
  assert_eq "case15c(${spv:-empty}) event still written" "token_ledger" "$(printf '%s' "$LINE15C" | jq -r '.event')"
done

echo "== 16. advisory_total — valid int emitted / unset absent / invalid absent =="
TRANSCRIPT16="$SANDBOX/agent-transcript-16.jsonl"
printf 'JJJJJJ' > "$TRANSCRIPT16"   # 6 bytes
# 16a: LOOMWRIGHT_ADVISORY_TOTAL_BYTES=4096 → advisory_total:4096 + advisory_total_kind present.
PAYLOAD16A="$SANDBOX/advisory-total-on-payload.json"
jq -n --arg tp "$TRANSCRIPT16" '{
  session_id: "fixture-token-ledger-advisorytotal-on-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD16A"
OUT16A="$(run_sut_at "4096" "$PAYLOAD16A")"
RC16A="$(printf '%s\n' "$OUT16A" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case16a exit 0" "0" "$RC16A"
LINE16A="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-advisorytotal-on-001.jsonl" 2>/dev/null)"
assert_eq "case16a advisory_total=4096" "4096" "$(printf '%s' "$LINE16A" | jq -r '.advisory_total')"
assert_eq "case16a advisory_total_kind" "context_bytes" "$(printf '%s' "$LINE16A" | jq -r '.advisory_total_kind')"
# Must be the JSON number 4096, not the string "4096".
if printf '%s' "$LINE16A" | jq -e '.advisory_total == 4096' >/dev/null 2>&1; then
  ok "case16a advisory_total is a JSON number"
else
  no "case16a advisory_total is not a JSON number"
fi
# 16a2: "0" is a valid non-negative integer → emitted (not treated as absent/false-y).
PAYLOAD16A2="$SANDBOX/advisory-total-zero-payload.json"
jq -n --arg tp "$TRANSCRIPT16" '{
  session_id: "fixture-token-ledger-advisorytotal-zero-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD16A2"
OUT16A2="$(run_sut_at "0" "$PAYLOAD16A2")"
RC16A2="$(printf '%s\n' "$OUT16A2" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case16a2 exit 0" "0" "$RC16A2"
LINE16A2="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-advisorytotal-zero-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE16A2" | jq -e '.advisory_total == 0' >/dev/null 2>&1; then
  ok "case16a2 advisory_total=0 emitted (zero is valid, not absent)"
else
  no "case16a2 advisory_total=0 not emitted as JSON number 0"
fi
# 16b: unset → both fields absent (run_sut scrubs the env var).
PAYLOAD16B="$SANDBOX/advisory-total-unset-payload.json"
jq -n --arg tp "$TRANSCRIPT16" '{
  session_id: "fixture-token-ledger-advisorytotal-unset-001",
  agent_type: "loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD16B"
OUT16B="$(run_sut "$PAYLOAD16B")"
RC16B="$(printf '%s\n' "$OUT16B" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case16b exit 0" "0" "$RC16B"
LINE16B="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-advisorytotal-unset-001.jsonl" 2>/dev/null)"
if printf '%s' "$LINE16B" | jq -e 'has("advisory_total") or has("advisory_total_kind")' >/dev/null 2>&1; then
  no "case16b advisory_total(_kind) present despite unset env"
else
  ok "case16b advisory_total(_kind) absent when env unset"
fi
# 16c: negative / float / non-numeric / empty / hex-like / exponent → both fields
# absent, event still written.
for atv in "-1" "3.5" "abc" "" "1e3" "0x10"; do
  ATSLUG="$(printf '%s' "$atv" | tr -cd 'a-z0-9')"
  ATSID="fixture-token-ledger-advisorytotal-off-${ATSLUG:-empty}-001"
  PAYLOAD16C="$SANDBOX/advisory-total-off-${ATSLUG:-empty}-payload.json"
  jq -n --arg tp "$TRANSCRIPT16" --arg sid "$ATSID" '{
    session_id: $sid,
    agent_type: "loomwright:code-reviewer",
    agent_transcript_path: $tp
  }' > "$PAYLOAD16C"
  OUT16C="$(run_sut_at "$atv" "$PAYLOAD16C")"
  RC16C="$(printf '%s\n' "$OUT16C" | grep '^RC=' | tail -1 | cut -d= -f2)"
  assert_eq "case16c(${atv:-empty}) exit 0" "0" "$RC16C"
  LINE16C="$(tail -1 "$SANDBOX/.supervisor/logs/${ATSID}.jsonl" 2>/dev/null)"
  if printf '%s' "$LINE16C" | jq -e 'has("advisory_total") or has("advisory_total_kind")' >/dev/null 2>&1; then
    no "case16c(${atv:-empty}) advisory_total(_kind) present despite invalid value"
  else
    ok "case16c(${atv:-empty}) advisory_total(_kind) absent on invalid value"
  fi
  # The line itself must still be written (marker never drops the event).
  assert_eq "case16c(${atv:-empty}) event still written" "token_ledger" "$(printf '%s' "$LINE16C" | jq -r '.event')"
done

echo "== 17. run ownership gate (loom_log_owner) =="
# The log's FIRST line records who opened the run. Only that session may join
# it. A `running` state.md is NOT sufficient authority on its own — that is the
# whole point of this gate.
OWN_TRANSCRIPT="$SANDBOX/ownership-transcript.jsonl"
printf 'HHHHHHHH' > "$OWN_TRANSCRIPT"   # 8 bytes

BROKEN_BIN="$SANDBOX/broken-bin"
mkdir -p "$BROKEN_BIN"
printf '#!/bin/sh\nexit 1\n' > "$BROKEN_BIN/jq"
chmod +x "$BROKEN_BIN/jq"

count_lines() { wc -l < "$1" 2>/dev/null | tr -d '[:space:]'; }

write_running_state() {
  # Usage: write_running_state <plugin-session-id>
  # A `running` state.md naming that run — the authority the gate deliberately
  # does NOT treat as sufficient.
  local psid="$1"
  mkdir -p "$SANDBOX/.supervisor"
  cat > "$SANDBOX/.supervisor/state.md" <<EOF
## Session
- session_id: $psid
- status: running
- phase: EXECUTE
- branch: feature/ownership
EOF
}

seed_owned_log() {
  # Usage: seed_owned_log <plugin-session-id> <owner-cc-session-id>
  # Both ids are REQUIRED positionally and neither has a default: a case must
  # state the owner it is asserting against, so no shared-fixture default can
  # disarm the assertion under test.
  local psid="$1" owner="$2"
  mkdir -p "$SANDBOX/.supervisor/logs"
  printf '{"event":"token_ledger","session_id":"%s","cc_session_id":"%s"}\n' "$psid" "$owner" \
    > "$SANDBOX/.supervisor/logs/${psid}.jsonl"
  write_running_state "$psid"
}

make_own_payload() {
  # Usage: make_own_payload <file> <cc-session-id>
  local file="$1" cc="$2"
  jq -n --arg cc "$cc" --arg tp "$OWN_TRANSCRIPT" '{
    session_id: $cc,
    agent_type: "loomwright:code-reviewer",
    agent_transcript_path: $tp
  }' > "$file"
}

echo "-- 17a. owner matches -> still joins the plugin session id (AC-1) --"
seed_owned_log "sid-owner-17" "cc-owner-17"
OWNLOG17="$SANDBOX/.supervisor/logs/sid-owner-17.jsonl"
make_own_payload "$SANDBOX/own17a.json" "cc-owner-17"
OUT17A="$(run_sut "$SANDBOX/own17a.json")"
assert_eq "case17a exit 0" "0" "$(printf '%s\n' "$OUT17A" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case17a owned log grew by exactly one line" "2" "$(count_lines "$OWNLOG17")"
LINE17A="$(tail -1 "$OWNLOG17")"
assert_eq "case17a joined on the PLUGIN session id" "sid-owner-17" "$(printf '%s' "$LINE17A" | jq -r '.session_id')"
assert_eq "case17a cc_session_id retained" "cc-owner-17" "$(printf '%s' "$LINE17A" | jq -r '.cc_session_id')"
if [ -f "$SANDBOX/.supervisor/logs/cc-owner-17.jsonl" ]; then
  no "case17a owner was wrongly diverted to its own cc-uuid log"
else
  ok "case17a no cc-uuid log for the owner (joined, not diverted)"
fi

echo "-- 17b. foreign session -> own log file, owned log line COUNT unchanged (AC-2) --"
COUNT17B_BEFORE="$(count_lines "$OWNLOG17")"
make_own_payload "$SANDBOX/own17b.json" "cc-foreign-17"
OUT17B="$(run_sut "$SANDBOX/own17b.json")"
assert_eq "case17b exit 0" "0" "$(printf '%s\n' "$OUT17B" | grep '^RC=' | tail -1 | cut -d= -f2)"
FOREIGNLOG17="$SANDBOX/.supervisor/logs/cc-foreign-17.jsonl"
if [ -f "$FOREIGNLOG17" ]; then ok "case17b line landed in <foreign-uuid>.jsonl"; else no "case17b foreign log missing"; fi
assert_eq "case17b owned log line count UNCHANGED" "$COUNT17B_BEFORE" "$(count_lines "$OWNLOG17")"
assert_eq "case17b foreign line carries the foreign id" "cc-foreign-17" "$(tail -1 "$FOREIGNLOG17" 2>/dev/null | jq -r '.session_id')"

echo "-- 17c. ABSENT log -> ADOPT (AC-3) --"
write_running_state "sid-adopt-absent"
rm -f "$SANDBOX/.supervisor/logs/sid-adopt-absent.jsonl"
make_own_payload "$SANDBOX/own17c.json" "cc-any-17c"
OUT17C="$(run_sut "$SANDBOX/own17c.json")"
assert_eq "case17c exit 0" "0" "$(printf '%s\n' "$OUT17C" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case17c adopted the plugin session id (absent log)" "sid-adopt-absent" \
  "$(tail -1 "$SANDBOX/.supervisor/logs/sid-adopt-absent.jsonl" 2>/dev/null | jq -r '.session_id')"
if [ -f "$SANDBOX/.supervisor/logs/cc-any-17c.jsonl" ]; then
  no "case17c refused on an absent log (must ADOPT)"
else
  ok "case17c no cc-uuid fallback log (absent log ADOPTS)"
fi

echo "-- 17d. EMPTY log -> ADOPT (AC-3) --"
write_running_state "sid-adopt-empty"
mkdir -p "$SANDBOX/.supervisor/logs"
: > "$SANDBOX/.supervisor/logs/sid-adopt-empty.jsonl"
make_own_payload "$SANDBOX/own17d.json" "cc-any-17d"
OUT17D="$(run_sut "$SANDBOX/own17d.json")"
assert_eq "case17d exit 0" "0" "$(printf '%s\n' "$OUT17D" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case17d adopted the plugin session id (empty log)" "sid-adopt-empty" \
  "$(tail -1 "$SANDBOX/.supervisor/logs/sid-adopt-empty.jsonl" 2>/dev/null | jq -r '.session_id')"
if [ -f "$SANDBOX/.supervisor/logs/cc-any-17d.jsonl" ]; then
  no "case17d refused on an empty log (must ADOPT)"
else
  ok "case17d no cc-uuid fallback log (empty log ADOPTS)"
fi

echo "-- 17e. UNREADABLE log -> ADOPT (AC-3) --"
# Seeded with a FOREIGN owner on purpose: if the gate could read this file it
# would REJECT and divert to cc-any-17e.jsonl, so the absence of that file is a
# discriminating assertion, not a vacuous one. The adopted append to a mode-000
# file fails and is absorbed (fail-SAFE), which is why the owned log is also
# asserted unchanged.
write_running_state "sid-adopt-unreadable"
UNREADABLE17="$SANDBOX/.supervisor/logs/sid-adopt-unreadable.jsonl"
printf '{"event":"token_ledger","session_id":"sid-adopt-unreadable","cc_session_id":"cc-someone-else"}\n' > "$UNREADABLE17"
chmod 000 "$UNREADABLE17" 2>/dev/null || true
make_own_payload "$SANDBOX/own17e.json" "cc-any-17e"
OUT17E="$(run_sut "$SANDBOX/own17e.json")"
assert_eq "case17e exit 0" "0" "$(printf '%s\n' "$OUT17E" | grep '^RC=' | tail -1 | cut -d= -f2)"
if [ -f "$SANDBOX/.supervisor/logs/cc-any-17e.jsonl" ]; then
  no "case17e refused on an unreadable log (must ADOPT, not divert)"
else
  ok "case17e no cc-uuid fallback log (unreadable log ADOPTS)"
fi
chmod 644 "$UNREADABLE17" 2>/dev/null || true
assert_eq "case17e unreadable log left untouched" "1" "$(count_lines "$UNREADABLE17")"

echo "-- 17f. first line carries NO cc_session_id -> ADOPT (AC-3) --"
write_running_state "sid-adopt-noowner"
NOOWNER17="$SANDBOX/.supervisor/logs/sid-adopt-noowner.jsonl"
printf '{"event":"token_ledger","session_id":"sid-adopt-noowner"}\n' > "$NOOWNER17"
make_own_payload "$SANDBOX/own17f.json" "cc-any-17f"
OUT17F="$(run_sut "$SANDBOX/own17f.json")"
assert_eq "case17f exit 0" "0" "$(printf '%s\n' "$OUT17F" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case17f adopted the plugin session id (no cc_session_id on line 1)" "2" "$(count_lines "$NOOWNER17")"
assert_eq "case17f adopted line joined on the plugin sid" "sid-adopt-noowner" \
  "$(tail -1 "$NOOWNER17" | jq -r '.session_id')"
if [ -f "$SANDBOX/.supervisor/logs/cc-any-17f.jsonl" ]; then
  no "case17f refused when no owner was recorded (must ADOPT)"
else
  ok "case17f no cc-uuid fallback log (unrecorded owner ADOPTS)"
fi

echo "-- 17g. functionally-broken jq -> exit 0 and ADOPT (AC-8) --"
# jq is on PATH and executable but always fails — `command -v jq` cannot see
# this. The owner becomes unreadable, so the fail-SAFE direction is ADOPT even
# though the payload carries a foreign id.
seed_owned_log "sid-brokenjq-17" "cc-owner-brokenjq"
BROKENLOG17="$SANDBOX/.supervisor/logs/sid-brokenjq-17.jsonl"
make_own_payload "$SANDBOX/own17g.json" "cc-foreign-brokenjq"
OUT17G="$(run_sut_brokenjq "$SANDBOX/own17g.json")"
assert_eq "case17g exit 0 with a broken jq" "0" "$(printf '%s\n' "$OUT17G" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case17g broken jq ADOPTS (owned log grew)" "2" "$(count_lines "$BROKENLOG17")"
if [ -f "$SANDBOX/.supervisor/logs/cc-foreign-brokenjq.jsonl" ]; then
  no "case17g broken jq took the refuse branch (must fail SAFE to ADOPT)"
else
  ok "case17g broken jq did not divert to a cc-uuid log"
fi

echo "== 18. agent identity: PAYLOAD ONLY — no env fallback (AC-7) =="
# No state.md from here on: these cases are about the emitted line's fields,
# not about which run it joins.
rm -f "$SANDBOX/.supervisor/state.md" 2>/dev/null || true
AT_TRANSCRIPT="$SANDBOX/agent-type-transcript.jsonl"
printf 'IIII' > "$AT_TRANSCRIPT"   # 4 bytes

# 18a — the env var is set and MUST be ignored. This emitter is registered under
# three SubagentStop matchers and more than one block runs for an untyped
# payload, so a matcher-derived agent_type would stamp two different fabricated
# identities onto one completion (and would also make the case-19 guard unable
# to fire, since the two lines would no longer be byte-identical).
PAYLOAD18A="$SANDBOX/agenttype-envonly.json"
jq -n --arg tp "$AT_TRANSCRIPT" '{
  session_id: "fixture-token-ledger-agenttype-env-001",
  agent_transcript_path: $tp
}' > "$PAYLOAD18A"
OUT18A="$(run_sut_agent "loomwright:code-reviewer" "$PAYLOAD18A")"
assert_eq "case18a exit 0" "0" "$(printf '%s\n' "$OUT18A" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE18A="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-agenttype-env-001.jsonl" 2>/dev/null)"
# Absence asserted as key absence — NOT `== ""` and NOT `== null`.
assert_eq "case18a LOOMWRIGHT_AGENT_TYPE is IGNORED (key absent, never invented)" "false" \
  "$(printf '%s' "$LINE18A" | jq -r 'has("agent_type")')"
assert_eq "case18a the event line is still written" "token_ledger" \
  "$(printf '%s' "$LINE18A" | jq -r '.event')"

# 18b — control for 18a: the field is not simply always absent; a payload that
# CARRIES agent_type still emits it, and the env value does not override it.
PAYLOAD18B="$SANDBOX/agenttype-both.json"
jq -n --arg tp "$AT_TRANSCRIPT" '{
  session_id: "fixture-token-ledger-agenttype-both-001",
  agent_type: "loomwright:loomwright:code-reviewer",
  agent_transcript_path: $tp
}' > "$PAYLOAD18B"
OUT18B="$(run_sut_agent "loomwright:env-must-lose" "$PAYLOAD18B")"
assert_eq "case18b exit 0" "0" "$(printf '%s\n' "$OUT18B" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE18B="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-agenttype-both-001.jsonl" 2>/dev/null)"
assert_eq "case18b payload agent_type is emitted verbatim" "loomwright:loomwright:code-reviewer" \
  "$(printf '%s' "$LINE18B" | jq -r '.agent_type // empty')"

# 18c — neither source: key absent with the env var scrubbed entirely.
PAYLOAD18C="$SANDBOX/agenttype-neither.json"
jq -n --arg tp "$AT_TRANSCRIPT" '{
  session_id: "fixture-token-ledger-agenttype-none-001",
  agent_transcript_path: $tp
}' > "$PAYLOAD18C"
OUT18C="$(run_sut "$PAYLOAD18C")"
assert_eq "case18c exit 0" "0" "$(printf '%s\n' "$OUT18C" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE18C="$(tail -1 "$SANDBOX/.supervisor/logs/fixture-token-ledger-agenttype-none-001.jsonl" 2>/dev/null)"
# Absence asserted as key absence — NOT `== ""` and NOT `== null`, either of
# which a present-but-empty key would satisfy.
assert_eq "case18c agent_type key ABSENT when the payload supplies none" "false" \
  "$(printf '%s' "$LINE18C" | jq -r 'has("agent_type")')"
assert_eq "case18c the event line is still written" "token_ledger" \
  "$(printf '%s' "$LINE18C" | jq -r '.event')"

echo "== 19. adjacent-duplicate guard: suppress a repeat of the LAST line only =="
# The duplicate this guard exists for: more than one SubagentStop matcher block
# runs for a payload carrying no agent_type, so the SAME completion is emitted
# more than once, back-to-back, byte-identically.
DUP_TRANSCRIPT="$SANDBOX/dup-transcript.jsonl"
printf 'DDDDDDDD' > "$DUP_TRANSCRIPT"   # 8 bytes

# SAME-SECOND PRECONDITION (explicit, not accidental). `ts` has one-second
# granularity, so two firings are byte-identical ONLY when both land inside the
# same wall-clock second. The guard now also treats a pair differing in `ts`
# alone, within a two-second window, as one completion (case 21c), so 19a no
# longer depends on it — but 19c asserts BYTE-identity of lines 1 and 3, which
# does. The requirement is stated here instead of hoped for: each attempt starts immediately after a second
# ticks over (a full second of headroom) and any attempt that still straddled
# is discarded and re-run from a clean log. The bound below keeps an
# unachievable precondition LOUD (a counted FAIL naming it) rather than
# looping or silently retrying a real defect away. No assertion in 19a/19c is
# relaxed to tolerate a straddle.
DUP_ATTEMPT_MAX=8

wait_for_second_tick() {
  # Block until the UTC second changes, so the caller begins its firings at the
  # top of a fresh second. Fractional sleep is best-effort; where the platform
  # rejects it this degrades to a short spin, never to a hang.
  local start now
  start="$(date -u +%S 2>/dev/null || echo unavailable-start)"
  now="$start"
  while [ "$now" = "$start" ]; do
    sleep 0.02 2>/dev/null || true
    now="$(date -u +%S 2>/dev/null || echo unavailable-now)"
  done
}

# 19a — two firings, identical payloads → exactly ONE line.
DUP_SID="fixture-token-ledger-dupe-001"
PAYLOAD19A="$SANDBOX/dupe-payload.json"
jq -n --arg tp "$DUP_TRANSCRIPT" --arg sid "$DUP_SID" '{
  session_id: $sid,
  agent_transcript_path: $tp
}' > "$PAYLOAD19A"
LOG19A="$SANDBOX/.supervisor/logs/${DUP_SID}.jsonl"
OUT19A1=""
OUT19A2=""
DUP19A_SAMESEC=no
DUP19A_ATTEMPT=0
while [ "$DUP19A_ATTEMPT" -lt "$DUP_ATTEMPT_MAX" ]; do
  DUP19A_ATTEMPT=$((DUP19A_ATTEMPT + 1))
  rm -f "$LOG19A" 2>/dev/null || true
  wait_for_second_tick
  DUP19A_TS_BEFORE="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo before)"
  OUT19A1="$(run_sut "$PAYLOAD19A")"
  OUT19A2="$(run_sut "$PAYLOAD19A")"
  DUP19A_TS_AFTER="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo after)"
  # Both firings read the clock between BEFORE and AFTER, so equal endpoints
  # prove both stamped the same second — no inspection of the log needed (the
  # second line may legitimately not exist).
  if [ "$DUP19A_TS_BEFORE" = "$DUP19A_TS_AFTER" ]; then DUP19A_SAMESEC=yes; break; fi
done
if [ "$DUP19A_SAMESEC" != "yes" ]; then
  no "case19a PRECONDITION: could not land two firings inside ONE wall-clock second in $DUP_ATTEMPT_MAX attempts — the suppression assertions below are not meaningful on this host"
fi
assert_eq "case19a first firing exit 0" "0" "$(printf '%s\n' "$OUT19A1" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case19a second firing exit 0" "0" "$(printf '%s\n' "$OUT19A2" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case19a byte-identical repeat suppressed (log stays at ONE line)" "1" \
  "$(wc -l < "$LOG19A" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case19a the surviving line is the real event" "token_ledger" \
  "$(tail -1 "$LOG19A" | jq -r '.event')"

# 19b — CONTROL, the assertion that keeps 19a honest: a guard that suppressed
# everything would also pass 19a. Two firings differing in ONE field (the
# transcript byte count, which is part of the emitted line) must leave TWO lines.
DIFF_SID="fixture-token-ledger-dupe-002"
DIFF_TRANSCRIPT="$SANDBOX/dup-transcript-longer.jsonl"
printf 'DDDDDDDDDDDDDDDD' > "$DIFF_TRANSCRIPT"   # 16 bytes — different proxy size
PAYLOAD19B1="$SANDBOX/dupe-diff-1.json"
PAYLOAD19B2="$SANDBOX/dupe-diff-2.json"
jq -n --arg tp "$DUP_TRANSCRIPT" --arg sid "$DIFF_SID" '{
  session_id: $sid, agent_transcript_path: $tp
}' > "$PAYLOAD19B1"
jq -n --arg tp "$DIFF_TRANSCRIPT" --arg sid "$DIFF_SID" '{
  session_id: $sid, agent_transcript_path: $tp
}' > "$PAYLOAD19B2"
LOG19B="$SANDBOX/.supervisor/logs/${DIFF_SID}.jsonl"
OUT19B1="$(run_sut "$PAYLOAD19B1")"
assert_eq "case19b first firing exit 0" "0" "$(printf '%s\n' "$OUT19B1" | grep '^RC=' | tail -1 | cut -d= -f2)"
OUT19B2="$(run_sut "$PAYLOAD19B2")"
assert_eq "case19b second firing exit 0" "0" "$(printf '%s\n' "$OUT19B2" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case19b two DIFFERING firings both recorded (guard is not blanket suppression)" "2" \
  "$(wc -l < "$LOG19B" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case19b the two lines carry the two distinct proxy sizes" "8 16" \
  "$(jq -r '.token_proxy_transcript_bytes' "$LOG19B" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"

# 19c — a NON-adjacent repeat still appends: the guard compares only the LAST
# line, so A,B,A must leave THREE lines. This bounds the suppression to the
# consecutive case rather than de-duplicating the whole log.
NADJ_SID="fixture-token-ledger-dupe-003"
PAYLOAD19C1="$SANDBOX/dupe-nonadj-1.json"
PAYLOAD19C2="$SANDBOX/dupe-nonadj-2.json"
jq -n --arg tp "$DUP_TRANSCRIPT" --arg sid "$NADJ_SID" '{
  session_id: $sid, agent_transcript_path: $tp
}' > "$PAYLOAD19C1"
jq -n --arg tp "$DIFF_TRANSCRIPT" --arg sid "$NADJ_SID" '{
  session_id: $sid, agent_transcript_path: $tp
}' > "$PAYLOAD19C2"
LOG19C="$SANDBOX/.supervisor/logs/${NADJ_SID}.jsonl"
OUT19C3=""
DUP19C_SAMESEC=no
DUP19C_ATTEMPT=0
while [ "$DUP19C_ATTEMPT" -lt "$DUP_ATTEMPT_MAX" ]; do
  DUP19C_ATTEMPT=$((DUP19C_ATTEMPT + 1))
  rm -f "$LOG19C" 2>/dev/null || true
  wait_for_second_tick
  DUP19C_TS_BEFORE="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo before)"
  run_sut "$PAYLOAD19C1" >/dev/null    # A
  run_sut "$PAYLOAD19C2" >/dev/null    # B
  OUT19C3="$(run_sut "$PAYLOAD19C1")"  # A again — no longer the last line
  DUP19C_TS_AFTER="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo after)"
  # A and its repeat must share a second for line 1 and line 3 to be byte
  # identical; bounding the whole triple is the simplest sufficient condition.
  if [ "$DUP19C_TS_BEFORE" = "$DUP19C_TS_AFTER" ]; then DUP19C_SAMESEC=yes; break; fi
done
if [ "$DUP19C_SAMESEC" != "yes" ]; then
  no "case19c PRECONDITION: could not land the A,B,A triple inside ONE wall-clock second in $DUP_ATTEMPT_MAX attempts — the byte-identity assertion below is not meaningful on this host"
fi
assert_eq "case19c third firing exit 0" "0" "$(printf '%s\n' "$OUT19C3" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case19c non-adjacent repeat still appends (A,B,A ⇒ 3 lines)" "3" \
  "$(wc -l < "$LOG19C" 2>/dev/null | tr -d '[:space:]')"
assert_eq "case19c line 1 and line 3 are byte-identical (a true repeat, not a variant)" "same" \
  "$( [ "$(sed -n '1p' "$LOG19C")" = "$(sed -n '3p' "$LOG19C")" ] && echo same || echo differ )"

echo "== 20. agent_scope: WHICH THREAD, derived from the payload transcript path only =="
# The field exists so a reader can tell the two reasons for a missing agent_type
# apart: the session's own thread (positively identified) versus an identity that
# genuinely is not known. Every case below asserts a POSITIVE match or an ABSENT
# key — never "" and never null, the same discipline as case 18.
SCOPE_SUB_DIR="$SANDBOX/scope-transcripts/subagents"
mkdir -p "$SCOPE_SUB_DIR" 2>/dev/null || true

# 20a — MAIN: no agent_transcript_path, and transcript_path basenamed for the
# session itself. This is the shape the live log showed for every untyped lane.
SC_A_SID="fixture-token-ledger-scope-main-001"
SC_A_TP="$SANDBOX/scope-transcripts/${SC_A_SID}.jsonl"
printf 'MMMM' > "$SC_A_TP"
PAYLOAD20A="$SANDBOX/scope-main.json"
jq -n --arg tp "$SC_A_TP" --arg sid "$SC_A_SID" '{
  session_id: $sid, agent_id: "a1111111111111111", transcript_path: $tp
}' > "$PAYLOAD20A"
OUT20A="$(run_sut "$PAYLOAD20A")"
assert_eq "case20a exit 0" "0" "$(printf '%s\n' "$OUT20A" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20A="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_A_SID}.jsonl" 2>/dev/null)"
assert_eq "case20a session-named transcript ⇒ agent_scope main" "main" \
  "$(printf '%s' "$LINE20A" | jq -r '.agent_scope // empty')"
assert_eq "case20a agent_type stays ABSENT (scope is not a role)" "false" \
  "$(printf '%s' "$LINE20A" | jq -r 'has("agent_type")')"

# 20b — SUBAGENT: an agent_transcript_path basenamed agent-<agent_id>.jsonl.
SC_B_SID="fixture-token-ledger-scope-sub-001"
SC_B_AID="a2222222222222222"
SC_B_ATP="$SCOPE_SUB_DIR/agent-${SC_B_AID}.jsonl"
printf 'SSSS' > "$SC_B_ATP"
PAYLOAD20B="$SANDBOX/scope-sub.json"
jq -n --arg atp "$SC_B_ATP" --arg tp "$SANDBOX/scope-transcripts/${SC_B_SID}.jsonl" \
      --arg sid "$SC_B_SID" --arg aid "$SC_B_AID" '{
  session_id: $sid, agent_id: $aid, transcript_path: $tp, agent_transcript_path: $atp
}' > "$PAYLOAD20B"
OUT20B="$(run_sut "$PAYLOAD20B")"
assert_eq "case20b exit 0" "0" "$(printf '%s\n' "$OUT20B" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20B="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_B_SID}.jsonl" 2>/dev/null)"
assert_eq "case20b agent-<id> transcript ⇒ agent_scope subagent" "subagent" \
  "$(printf '%s' "$LINE20B" | jq -r '.agent_scope // empty')"

# 20c — NEITHER: a transcript_path that names no thread we can recognise. The
# key must be ABSENT, not defaulted to either value.
SC_C_SID="fixture-token-ledger-scope-none-001"
SC_C_TP="$SANDBOX/scope-transcripts/unrelated.jsonl"
printf 'NNNN' > "$SC_C_TP"
PAYLOAD20C="$SANDBOX/scope-none.json"
jq -n --arg tp "$SC_C_TP" --arg sid "$SC_C_SID" '{
  session_id: $sid, agent_id: "a3333333333333333", transcript_path: $tp
}' > "$PAYLOAD20C"
OUT20C="$(run_sut "$PAYLOAD20C")"
assert_eq "case20c exit 0" "0" "$(printf '%s\n' "$OUT20C" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20C="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_C_SID}.jsonl" 2>/dev/null)"
assert_eq "case20c unrecognised transcript ⇒ agent_scope key ABSENT" "false" \
  "$(printf '%s' "$LINE20C" | jq -r 'has("agent_scope")')"
assert_eq "case20c the event line is still written" "token_ledger" \
  "$(printf '%s' "$LINE20C" | jq -r '.event')"

# 20d — THE ANTI-VACUITY ARM. A payload carrying an agent_transcript_path whose
# basename does NOT match agent-<agent_id>.jsonl must fall to ABSENT, never
# through to the main branch on the strength of its transcript_path. Without
# this, an `if`/`if` instead of `if`/`elif` would call a spawned agent whose
# transcript was renamed the session thread — the exact mislabel this field
# exists to prevent, in the opposite direction.
SC_D_SID="fixture-token-ledger-scope-mismatch-001"
SC_D_TP="$SANDBOX/scope-transcripts/${SC_D_SID}.jsonl"
SC_D_ATP="$SCOPE_SUB_DIR/agent-someone-else.jsonl"
printf 'DDDD' > "$SC_D_TP"
printf 'DDDD' > "$SC_D_ATP"
PAYLOAD20D="$SANDBOX/scope-mismatch.json"
jq -n --arg tp "$SC_D_TP" --arg atp "$SC_D_ATP" --arg sid "$SC_D_SID" '{
  session_id: $sid, agent_id: "a4444444444444444",
  transcript_path: $tp, agent_transcript_path: $atp
}' > "$PAYLOAD20D"
OUT20D="$(run_sut "$PAYLOAD20D")"
assert_eq "case20d exit 0" "0" "$(printf '%s\n' "$OUT20D" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20D="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_D_SID}.jsonl" 2>/dev/null)"
assert_eq "case20d agent transcript present but unmatched ⇒ ABSENT, never main" "false" \
  "$(printf '%s' "$LINE20D" | jq -r 'has("agent_scope")')"

# 20e — no agent_id at all: the subagent test has nothing to compare against, so
# the key stays ABSENT rather than being read off the path shape alone.
SC_E_SID="fixture-token-ledger-scope-noid-001"
SC_E_ATP="$SCOPE_SUB_DIR/agent-a5555555555555555.jsonl"
printf 'EEEE' > "$SC_E_ATP"
PAYLOAD20E="$SANDBOX/scope-noid.json"
jq -n --arg atp "$SC_E_ATP" --arg sid "$SC_E_SID" '{
  session_id: $sid, agent_transcript_path: $atp
}' > "$PAYLOAD20E"
OUT20E="$(run_sut "$PAYLOAD20E")"
assert_eq "case20e exit 0" "0" "$(printf '%s\n' "$OUT20E" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20E="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_E_SID}.jsonl" 2>/dev/null)"
assert_eq "case20e an AGENT transcript with no agent_id to compare against ⇒ ABSENT (the subagent arm alone)" "false" \
  "$(printf '%s' "$LINE20E" | jq -r 'has("agent_scope")')"


# 20f — THE OTHER SIDE OF 20e, and the branch the docs used to describe wrongly.
# `agent_id` gates the SUBAGENT arm only: that arm claims the transcript belongs
# to THIS agent, which is unanswerable without an id. `main` compares the path
# against cc_session_id and needs no id at all, so it is still recorded here. The
# fact is known and is not discarded; nothing downstream is misled either, since
# build-floor.sh builds lane rows only from lines carrying an agent_id, so a line
# like this reaches no lane. Asserted rather than left to the reader, because a
# blanket "omitted when agent_id is absent" claim would be false of this payload.
SC_F_SID="fixture-token-ledger-scope-main-noid-001"
SC_F_TP="$SANDBOX/scope-transcripts/${SC_F_SID}.jsonl"
printf 'FFFF' > "$SC_F_TP"
PAYLOAD20F="$SANDBOX/scope-main-noid.json"
jq -n --arg tp "$SC_F_TP" --arg sid "$SC_F_SID" '{
  session_id: $sid, transcript_path: $tp
}' > "$PAYLOAD20F"
OUT20F="$(run_sut "$PAYLOAD20F")"
assert_eq "case20f exit 0" "0" "$(printf '%s\n' "$OUT20F" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE20F="$(tail -1 "$SANDBOX/.supervisor/logs/${SC_F_SID}.jsonl" 2>/dev/null)"
assert_eq "case20f session-named transcript with NO agent_id still ⇒ main (agent_id gates only the subagent arm)" "main" \
  "$(printf '%s' "$LINE20F" | jq -r '.agent_scope // empty')"
assert_eq "case20f and the line carries no agent_id to have gated it" "false" \
  "$(printf '%s' "$LINE20F" | jq -r 'has("agent_id")')"


echo "== 21. the duplicate guard under CONCURRENT firings, which is how it actually fires =="
# Case 19 fires the guard SEQUENTIALLY and passes against a check-then-act guard,
# which is exactly why the field defect was invisible to this suite for a release.
# Claude Code runs the hooks matched to one event CONCURRENTLY, so two firings both
# read the log before either appended to it. Measured on a real /automate log
# written by a build that HAD the guard: 13 completions, 26 token_ledger lines, 13
# adjacent byte-identical pairs, 0 of 13 suppressed — while an idle session on the
# same build caught most. That spread is a race, and no sequential test can see it.
#
# THE WINDOW IS INJECTED RATHER THAN RACED FOR, so this case is deterministic rather
# than flaky: a `sleep` is spliced between the guard's read and its append. The SAME
# splice is applied to BOTH arms and the only difference between them is whether the
# lock is taken, so a difference in the line count is attributable to the lock alone.
#
# THE LOG IS SEEDED FIRST, and that is load-bearing rather than tidiness. The guard
# body sits inside `if [ -f "$LOG_FILE" ]`, so on a log that does not exist yet the
# FIRST firing skips the whole block — window included — and appends immediately,
# after which the second firing reads a file that already holds the line and
# suppresses itself. The race then cannot occur and both arms return 1, which is a
# green control that proves nothing. Measured: with no seed both arms returned 1;
# with the seed, 2 and 3. A real log always has prior lines, so seeding is also the
# honest shape.
CONC_DIR="$SANDBOX/concurrency"
mkdir -p "$CONC_DIR"

# `#` as the delimiter, never `|`: the matched line ends in `|| true` and a `|`
# delimiter makes that a syntax error the surrounding `2>/dev/null` would hide.
sed 's#^  _last_line="$(tail -1 "$LOG_FILE" 2>/dev/null || true)"#&; sleep 0.3#' \
  "$SUT" > "$CONC_DIR/widened-locked.sh" 2>/dev/null
# The control's window is a BARRIER, not the 0.3 s sleep: after its tail read each firing counts itself into
# "$_lock.readers" and waits (bounded, 30 s) until both have, so both read the seed and both append however late
# the second one starts. With the sleep, a second firing that started more than 0.3 s after the first (a loaded
# machine) read the first's line, deduplicated, and the control saw 2. The locked case keeps the sleep: a
# working lock serialises the pair whatever the timing, and a barrier there would only wait out its bound.
sed -e 's#^  if ( set -C; : > "$_lock" ) 2>/dev/null; then#  if false; then#' \
  -e 's#^  _last_line="$(tail -1 "$LOG_FILE" 2>/dev/null || true)"; sleep 0.3$#  _last_line="$(tail -1 "$LOG_FILE" 2>/dev/null || true)"; printf . >> "$_lock.readers"; _b=0; while [ "$(cat "$_lock.readers" 2>/dev/null | wc -c | tr -d " ")" -lt 2 ] \&\& [ "$_b" -lt 600 ]; do sleep 0.05; _b=$((_b + 1)); done#' \
  "$CONC_DIR/widened-locked.sh" > "$CONC_DIR/widened-unlocked.sh" 2>/dev/null
grep -qF -- '_lock.readers' "$CONC_DIR/widened-unlocked.sh" 2>/dev/null || : > "$CONC_DIR/widened-unlocked.sh"

# ANTI-VACUITY, and each variant is compared against ITS OWN INPUT rather than
# against $SUT: widened-unlocked differs from $SUT by the splice alone, so a
# comparison against $SUT would pass with the lock still perfectly intact — the
# control would then be running the shipped code twice under two names.
CONC_STAGED=1
[ -s "$CONC_DIR/widened-locked.sh" ] && ! cmp -s "$CONC_DIR/widened-locked.sh" "$SUT" || CONC_STAGED=0
[ -s "$CONC_DIR/widened-unlocked.sh" ] && ! cmp -s "$CONC_DIR/widened-unlocked.sh" "$CONC_DIR/widened-locked.sh" || CONC_STAGED=0
for _v in widened-locked widened-unlocked; do
  bash -n "$CONC_DIR/$_v.sh" 2>/dev/null || CONC_STAGED=0
done
if [ "$CONC_STAGED" != "1" ]; then
  no "case21 could not stage the widened variants — the concurrency case proves nothing"
else
  conc_run() { # conc_run <script> <session-id> -> line count INCLUDING the seed line
    local script="$1" sid="$2" tp payload
    tp="$SANDBOX/conc-${sid}.jsonl"; printf 'CCCCCCCC' > "$tp"
    payload="$SANDBOX/conc-${sid}.json"
    jq -n --arg tp "$tp" --arg sid "$sid" '{session_id: $sid, transcript_path: $tp}' > "$payload"
    mkdir -p "$SANDBOX/.supervisor/logs"
    printf '%s\n' '{"event":"seed-so-the-guard-block-is-reached"}' > "$SANDBOX/.supervisor/logs/${sid}.jsonl"
    wait_for_second_tick
    ( cd "$SANDBOX" && bash "$script" < "$payload" >/dev/null 2>&1 ) &
    ( cd "$SANDBOX" && bash "$script" < "$payload" >/dev/null 2>&1 ) &
    wait
    wc -l < "$SANDBOX/.supervisor/logs/${sid}.jsonl" 2>/dev/null | tr -d ' '
  }
  CONC_A="$(conc_run "$CONC_DIR/widened-locked.sh" "fixture-conc-locked-001")"
  CONC_B="$(conc_run "$CONC_DIR/widened-unlocked.sh" "fixture-conc-unlocked-001")"
  assert_eq "case21a two CONCURRENT firings of one completion append exactly ONE line (seed + 1 = 2) — the read and the append are one critical section" "2" "$CONC_A"
  assert_eq "case21b MUTATION CONTROL: with the lock neutered (the window a barrier both firings must reach), the same two firings append TWO (seed + 2 = 3) — the check-then-act guard this replaced, failing the way it failed in the field" "3" "$CONC_B"
fi

# 21c-21e — THE STRADDLE, which is how case 21a still flaked on loaded CI runners with
# the lock working. `ts` is stamped per FIRING, before the lock, so two firings of one
# completion whose stamps land either side of a second boundary differ in `ts` alone,
# and a byte-identity compare appends both however well the lock serialises it.
# wait_for_second_tick above only makes that rare: on a busy runner the startup before
# the stamp can still cross the tick. Measured in a 15-way fan-out stress loop under
# CPU load: every duplicate carried two distinct seconds and no firing had timed out on
# the lock. The straddle is INJECTED here (a `date` shim on PATH) rather than raced
# for, and it crosses a DAY boundary so a compare of the trailing seconds alone could
# not pass it. 21d is the control: only the `ts`-window compare is neutered, and the
# duplicate must come back. 21e bounds the window: the same completion's content ten
# seconds later is a later stop and is still appended.
STR_DIR="$SANDBOX/straddle"
mkdir -p "$STR_DIR/bin"
printf '#!/bin/sh\nprintf "%%s\\n" "$FAKE_TS"\n' > "$STR_DIR/bin/date"
chmod +x "$STR_DIR/bin/date"
sed 's#^  if \[ -n "$_last_line" \] && \[ -n "$TS_WINDOW" \] && \[ -n "$UTC_TS" \]; then#  if false; then#' \
  "$CONC_DIR/widened-locked.sh" > "$STR_DIR/no-window.sh" 2>/dev/null
STR_STAGED=1
[ -s "$CONC_DIR/widened-locked.sh" ] || STR_STAGED=0
[ -s "$STR_DIR/no-window.sh" ] && ! cmp -s "$STR_DIR/no-window.sh" "$CONC_DIR/widened-locked.sh" || STR_STAGED=0
bash -n "$STR_DIR/no-window.sh" 2>/dev/null || STR_STAGED=0
if [ "$STR_STAGED" != "1" ]; then
  no "case21c could not stage the straddle variants — the straddle case proves nothing"
else
  str_run() { # str_run <script> <session-id> <ts-1> <ts-2> -> line count INCLUDING the seed line
    local script="$1" sid="$2" tp payload
    tp="$SANDBOX/str-${sid}.jsonl"; printf 'SSSSSSSS' > "$tp"
    payload="$SANDBOX/str-${sid}.json"
    jq -n --arg tp "$tp" --arg sid "$sid" '{session_id: $sid, transcript_path: $tp}' > "$payload"
    mkdir -p "$SANDBOX/.supervisor/logs"
    printf '%s\n' '{"event":"seed-so-the-guard-block-is-reached"}' > "$SANDBOX/.supervisor/logs/${sid}.jsonl"
    ( cd "$SANDBOX" && PATH="$STR_DIR/bin:$PATH" FAKE_TS="$3" bash "$script" < "$payload" >/dev/null 2>&1 ) &
    ( cd "$SANDBOX" && PATH="$STR_DIR/bin:$PATH" FAKE_TS="$4" bash "$script" < "$payload" >/dev/null 2>&1 ) &
    wait
    wc -l < "$SANDBOX/.supervisor/logs/${sid}.jsonl" 2>/dev/null | tr -d ' '
  }
  STR_C="$(str_run "$CONC_DIR/widened-locked.sh" "fixture-straddle-001" "2026-10-27T23:59:59Z" "2026-10-28T00:00:00Z")"
  STR_D="$(str_run "$STR_DIR/no-window.sh" "fixture-straddle-002" "2026-10-27T23:59:59Z" "2026-10-28T00:00:00Z")"
  STR_E="$(str_run "$CONC_DIR/widened-locked.sh" "fixture-straddle-003" "2026-10-28T00:00:00Z" "2026-10-28T00:00:10Z")"
  # The window's exact edges: TS_WINDOW_S is 2, inclusive, so 2s apart is one completion
  # and 3s apart is a later stop. 1s and 10s alone would not catch an off-by-one.
  STR_F="$(str_run "$CONC_DIR/widened-locked.sh" "fixture-straddle-004" "2026-10-28T00:00:00Z" "2026-10-28T00:00:02Z")"
  STR_G="$(str_run "$CONC_DIR/widened-locked.sh" "fixture-straddle-005" "2026-10-28T00:00:00Z" "2026-10-28T00:00:03Z")"
  assert_eq "case21c two CONCURRENT firings of one completion whose ts straddle a second (and a day) append exactly ONE line (seed + 1 = 2) — ts is per firing, not per completion" "2" "$STR_C"
  assert_eq "case21d MUTATION CONTROL: with only the ts-window compare neutered, the straddling pair appends TWO (seed + 2 = 3) — the byte-identity guard that let case 21a flake" "3" "$STR_D"
  assert_eq "case21e the window is bounded: the same content ten seconds later is a later stop and is still appended (seed + 2 = 3)" "3" "$STR_E"
  assert_eq "case21f the window's inclusive edge: stamps exactly TS_WINDOW_S (2s) apart are one completion (seed + 1 = 2)" "2" "$STR_F"
  assert_eq "case21g just past the edge: stamps 3s apart are a later stop and both append (seed + 2 = 3)" "3" "$STR_G"
  assert_eq "case21c the surviving line carries one of the two stamps" "yes" \
    "$(tail -1 "$SANDBOX/.supervisor/logs/fixture-straddle-001.jsonl" | jq -r 'if (.ts == "2026-10-27T23:59:59Z" or .ts == "2026-10-28T00:00:00Z") then "yes" else "no" end' 2>/dev/null)"
fi


echo "== 22. the lock's cleanup trap must not displace the always-exit-0 trap =="
# `trap` REPLACES a handler rather than composing with it, so the cleanup trap the
# lock installs can silently discard the `trap 'exit 0' EXIT` at the top of the SUT
# — the one mechanism that makes its "ALWAYS exits 0" invariant true. Raised by the
# CI reviewer on PR #196.
#
# THE REVIEWER'S STATED FAILURE MODE IS NOT THE REAL ONE, and this case asserts the
# real one. A signal is NOT it: bash re-raises after running the EXIT trap, so an
# interrupted run exits 143 with the original trap, with a cleanup-only trap, and
# with no trap at all — measured identical, so nothing regressed there and nothing
# here would detect a change. What DOES regress is the ordinary path the header
# names: `set -u` on, `set -e` off, so any unbound variable below is a fatal
# non-zero. Measured: original trap 0, cleanup-only 1, chained 0.
#
# So the probe is an unbound variable spliced in AFTER the trap is installed, which
# is the shape of every real `set -u` slip this trap exists to absorb.
TRAP_DIR="$SANDBOX/trap-invariant"
mkdir -p "$TRAP_DIR"
TRAP_ANCHOR='[ -n "$_have_lock" ] && trap '"'"'rm -f "$_lock" 2>/dev/null || true; exit 0'"'"' EXIT'
python3 - "$SUT" "$TRAP_DIR" "$TRAP_ANCHOR" <<'PYEOF' 2>/dev/null
import io, sys
src, out, anchor = sys.argv[1], sys.argv[2], sys.argv[3]
s = io.open(src, encoding='utf-8').read()
if s.count(anchor) == 1:
    # Arm A: the shipped chained trap, plus a fatal set -u slip after it.
    io.open(out + '/fatal-chained.sh', 'w').write(
        s.replace(anchor, anchor + '\necho "$NOPE_UNBOUND_PROBE"', 1))
    # Arm B: identical, except the trap no longer chains `exit 0`.
    unchained = anchor.replace('|| true; exit 0', '|| true')
    io.open(out + '/fatal-unchained.sh', 'w').write(
        s.replace(anchor, unchained + '\necho "$NOPE_UNBOUND_PROBE"', 1))
PYEOF

TRAP_STAGED=1
[ -s "$TRAP_DIR/fatal-chained.sh" ] && ! cmp -s "$TRAP_DIR/fatal-chained.sh" "$SUT" || TRAP_STAGED=0
[ -s "$TRAP_DIR/fatal-unchained.sh" ] && ! cmp -s "$TRAP_DIR/fatal-unchained.sh" "$TRAP_DIR/fatal-chained.sh" || TRAP_STAGED=0
if [ "$TRAP_STAGED" != "1" ]; then
  no "case22 could not stage the trap variants — the invariant case proves nothing"
else
  trap_rc() { # trap_rc <script> <session-id> -> exit status
    local script="$1" sid="$2" tp payload
    tp="$SANDBOX/trap-${sid}.jsonl"; printf 'TTTTTTTT' > "$tp"
    payload="$SANDBOX/trap-${sid}.json"
    jq -n --arg tp "$tp" --arg sid "$sid" '{session_id: $sid, transcript_path: $tp}' > "$payload"
    ( cd "$SANDBOX" && bash "$script" < "$payload" >/dev/null 2>&1 )
    printf '%s' "$?"
  }
  assert_eq "case22a a fatal set -u slip AFTER the lock is taken still exits 0 — the cleanup is chained onto the always-exit-0 trap, not substituted for it" \
    "0" "$(trap_rc "$TRAP_DIR/fatal-chained.sh" "fixture-trap-chained-001")"
  TRAP_B_RC="$(trap_rc "$TRAP_DIR/fatal-unchained.sh" "fixture-trap-unchained-001")"
  if [ "$TRAP_B_RC" = "0" ]; then
    no "case22b MUTATION CONTROL: an unchained cleanup trap must break the invariant, but the run still exited 0 — case22a proves nothing"
  else
    ok "case22b MUTATION CONTROL: dropping the chained 'exit 0' and changing nothing else exits $TRAP_B_RC — the invariant rests on the chain, not on the '|| true' inside the cleanup"
  fi
fi


echo "== 23. the guard still holds at the REAL matcher fan-out, not just at two =="
# Case 21 fires TWO invocations because that was the fan-out when it was written. Registering a
# lane emitter for every agent this plugin ships widened the matchers that run THIS script well
# past two — and an UNTYPED payload matches all of them at once, because a matcher only
# discriminates when the payload carries an `agent_type`. The `loomwright:worker` matcher joined
# them (parallel-automate/24 fix-now: worker spend was never ledgered), so one untyped completion
# now fans out to TWELVE concurrent invocations of this script against one file — every agent
# this plugin ships; case 26 pins that coverage against hooks.json.
# FAN_N is 15 rather than 12 on purpose: three more than production can produce, because headroom
# above the real figure is the safe direction for a control and an under-count is not. The dedupe is supposed to
# collapse them to a single line; at two invocations that was never in doubt, at fifteen the
# bounded lock wait (20 x 50ms) is a real budget that could be exhausted, and every invocation
# that gives up appends UNGUARDED by design. Asserted rather than reasoned about, because the
# failure mode is a partial collapse — some duplicates, not all — which no smaller case can see.
FAN_N=15
FAN_SID="fixture-token-ledger-fanout-001"
FAN_TP="$SANDBOX/fanout-transcript.jsonl"
printf 'FFFFFFFF' > "$FAN_TP"
FAN_PAYLOAD="$SANDBOX/fanout.json"
jq -n --arg tp "$FAN_TP" --arg sid "$FAN_SID" '{session_id: $sid, transcript_path: $tp}' > "$FAN_PAYLOAD"
mkdir -p "$SANDBOX/.supervisor/logs"
printf '%s\n' '{"event":"seed-so-the-guard-block-is-reached"}' > "$SANDBOX/.supervisor/logs/${FAN_SID}.jsonl"
wait_for_second_tick
fan_i=0
while [ "$fan_i" -lt "$FAN_N" ]; do
  ( cd "$SANDBOX" && bash "$SUT" < "$FAN_PAYLOAD" >/dev/null 2>&1 ) &
  fan_i=$((fan_i + 1))
done
wait
FAN_LINES="$(wc -l < "$SANDBOX/.supervisor/logs/${FAN_SID}.jsonl" 2>/dev/null | tr -d ' ')"
assert_eq "case23 $FAN_N concurrent firings of ONE completion still append exactly one line (seed + 1 = 2) — the lock budget survives the fan-out registering every agent creates" "2" "$FAN_LINES"


echo "== 24. real usage from the agent transcript (parallel-automate/24 F8) =="
TU_SID="fixture-token-ledger-transcript-usage-001"
TU_T="$SANDBOX/subagents/agent-tu001.jsonl"; mkdir -p "$SANDBOX/subagents"
# msg_A: three streamed lines, output 8, 8, 263 — stop_reason ONLY on the last (the real count).
# msg_B: no final line (older transcripts) — the per-field MAX (output 40) is counted.
# Plus the sub-objects real usage carries (cache_creation, service_tier) and a non-assistant line.
{
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"go"}}'
  for o in 8 8; do
    printf '{"type":"assistant","message":{"id":"msg_A","stop_reason":null,"usage":{"input_tokens":10,"output_tokens":%s,"cache_read_input_tokens":100,"cache_creation_input_tokens":50,"cache_creation":{"ephemeral_5m_input_tokens":50},"service_tier":"standard"}}}\n' "$o"
  done
  printf '%s\n' '{"type":"assistant","message":{"id":"msg_A","stop_reason":"tool_use","usage":{"input_tokens":10,"output_tokens":263,"cache_read_input_tokens":100,"cache_creation_input_tokens":50,"server_tool_use":{"web_search_requests":0}}}}'
  printf '%s\n' '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}'
  printf '%s\n' '{"type":"assistant","message":{"id":"msg_B","stop_reason":null,"usage":{"input_tokens":7,"output_tokens":5,"cache_read_input_tokens":200,"cache_creation_input_tokens":0}}}'
  printf '%s\n' '{"type":"assistant","message":{"id":"msg_B","stop_reason":null,"usage":{"input_tokens":7,"output_tokens":40,"cache_read_input_tokens":200,"cache_creation_input_tokens":0}}}'
  printf '%s\n' '{"type":"assistant", "message": not json "usage"'
} > "$TU_T"
# tu_payload <agent transcript> <session id> <agent id> — the case-24 payload, built once (no usage fields).
tu_payload() { jq -n --arg a "$1" --arg sid "$2" --arg aid "$3" '{session_id: $sid, agent_id: $aid, agent_transcript_path: $a}'; }
TU_PAYLOAD="$SANDBOX/tu.json"
tu_payload "$TU_T" "$TU_SID" tu001 > "$TU_PAYLOAD"
TU_LOG="$SANDBOX/.supervisor/logs/${TU_SID}.jsonl"
OUT24="$(run_sut "$TU_PAYLOAD")"
assert_eq "case24 exit 0" "0" "$(printf '%s\n' "$OUT24" | grep '^RC=' | tail -1 | cut -d= -f2)"
LINE24="$(tail -1 "$TU_LOG" 2>/dev/null)"
assert_eq "case24a output_tokens: msg_A's 263 counted ONCE + msg_B's max 40 (first line per id would read 13, every line 324)" \
  "303" "$(printf '%s' "$LINE24" | jq -r '.output_tokens')"
assert_eq "case24a input / cache_read / cache_create counted once per id" "17 300 50" \
  "$(printf '%s' "$LINE24" | jq -r '"\(.input_tokens) \(.cache_read_input_tokens) \(.cache_creation_input_tokens)"')"
assert_eq "case24b top-level INTEGER fields, transcript marker, real usage" "number number number number transcript false 2 msg_B" \
  "$(printf '%s' "$LINE24" | jq -r '"\(.input_tokens|type) \(.output_tokens|type) \(.cache_read_input_tokens|type) \(.cache_creation_input_tokens|type) \(.usage_source) \(.proxy) \(.usage_messages) \(.usage_last_message_id)"')"
assert_eq "case24b no proxy fields and no nested usage object" "false" \
  "$(printf '%s' "$LINE24" | jq -r 'has("token_proxy_kind") or has("token_proxy_transcript_bytes") or has("usage")')"
assert_eq "case24c read-token-ledger.sh sums it into a non-zero TOTAL" "INPUT=17 OUTPUT=303 CACHE_READ=300 CACHE_CREATE=50 TOTAL=670 EVENTS=1" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$TU_SID" --root "$SANDBOX")"
# 24d: the agent is resumed — its transcript grows by msg_C; the next stop counts msg_C only.
printf '%s\n' '{"type":"assistant","message":{"id":"msg_C","stop_reason":null,"usage":{"input_tokens":3,"output_tokens":2,"cache_read_input_tokens":400,"cache_creation_input_tokens":9}}}' >> "$TU_T"
printf '%s\n' '{"type":"assistant","message":{"id":"msg_C","stop_reason":"end_turn","usage":{"input_tokens":3,"output_tokens":30,"cache_read_input_tokens":400,"cache_creation_input_tokens":9}}}' >> "$TU_T"
run_sut "$TU_PAYLOAD" >/dev/null
assert_eq "case24d resumed agent: the next stop counts only the new id (msg_C)" "3 30 400 9 1 msg_C" \
  "$(tail -1 "$TU_LOG" | jq -r '"\(.input_tokens) \(.output_tokens) \(.cache_read_input_tokens) \(.cache_creation_input_tokens) \(.usage_messages) \(.usage_last_message_id)"')"
assert_eq "case24d … so the reader's TOTAL is the transcript's true sum, nothing counted twice" "TOTAL=1112" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$TU_SID" --root "$SANDBOX" | grep -oE 'TOTAL=[0-9]+')"
sleep 1   # a different ts, so the repeat below is not removed by the adjacent byte-identity guard
run_sut "$TU_PAYLOAD" >/dev/null
assert_eq "case24e a repeat stop with no new message appends nothing — same line count, same total" "2 TOTAL=1112" \
  "$(wc -l < "$TU_LOG" | tr -d ' ') $(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$TU_SID" --root "$SANDBOX" | grep -oE 'TOTAL=[0-9]+')"
# 24f: an agent transcript with no usage lines → the existing proxy line.
NU_SID="fixture-token-ledger-transcript-nousage-001"; NU_T="$SANDBOX/subagents/agent-nu001.jsonl"
printf '%s\n' '{"type":"user","message":{"content":"x"}}' '{"type":"assistant","message":{"id":"m","content":[]}}' > "$NU_T"
tu_payload "$NU_T" "$NU_SID" nu001 > "$SANDBOX/nu.json"
OUT24F="$(run_sut "$SANDBOX/nu.json")"
assert_eq "case24f no usage in the agent transcript ⇒ exit 0 + the proxy line (bytes, no usage_source)" \
  "0 true $(wc -c < "$NU_T" | tr -d ' ') false" \
  "$(printf '%s\n' "$OUT24F" | grep '^RC=' | tail -1 | cut -d= -f2) $(tail -1 "$SANDBOX/.supervisor/logs/${NU_SID}.jsonl" | jq -r '"\(.proxy) \(.token_proxy_transcript_bytes) \(has("usage_source"))"')"
# 24g: only transcript_path (the main session's own transcript) — never summed here.
MT_SID="fixture-token-ledger-transcript-main-001"
jq -n --arg t "$TU_T" --arg sid "$MT_SID" '{session_id: $sid, transcript_path: $t}' > "$SANDBOX/mt.json"
run_sut "$SANDBOX/mt.json" >/dev/null
assert_eq "case24g transcript_path alone ⇒ proxy line, the main thread is not summed" "true null" \
  "$(tail -1 "$SANDBOX/.supervisor/logs/${MT_SID}.jsonl" | jq -r '"\(.proxy) \(.output_tokens)"')"
# 24h: non-numeric usage values count 0 (a string, a float, a bool, a negative).
NN_SID="fixture-token-ledger-transcript-nonnum-001"; NN_T="$SANDBOX/subagents/agent-nn001.jsonl"
printf '%s\n' '{"type":"assistant","message":{"id":"n1","stop_reason":"end_turn","usage":{"input_tokens":"12","output_tokens":4.5,"cache_read_input_tokens":true,"cache_creation_input_tokens":-3}}}' \
  '{"type":"assistant","message":{"id":"n2","stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":2,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$NN_T"
tu_payload "$NN_T" "$NN_SID" nn001 > "$SANDBOX/nn.json"
run_sut "$SANDBOX/nn.json" >/dev/null
assert_eq "case24h non-numeric values count 0, the numeric message still counts" "1 2 0 0 2" \
  "$(tail -1 "$SANDBOX/.supervisor/logs/${NN_SID}.jsonl" | jq -r '"\(.input_tokens) \(.output_tokens) \(.cache_read_input_tokens) \(.cache_creation_input_tokens) \(.usage_messages)"')"

# 24i: the newest transcript line has NO message.id — the watermark must still be a position.
# m1 (output 100) + one id-less line (1) → stop; resumed, + m2 (7) → stop. True OUTPUT sum: 108.
AN_SID="fixture-token-ledger-transcript-anon-001"; AN_T="$SANDBOX/subagents/agent-an001.jsonl"
AN_LOG="$SANDBOX/.supervisor/logs/${AN_SID}.jsonl"
printf '%s\n' '{"type":"assistant","message":{"id":"m1","stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":100,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' \
  '{"type":"assistant","message":{"stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":1,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$AN_T"
tu_payload "$AN_T" "$AN_SID" an001 > "$SANDBOX/an.json"
run_sut "$SANDBOX/an.json" >/dev/null
assert_eq "case24i a trailing id-less line still records a watermark: the last id + the id-less lines after it" "101 m1 1" \
  "$(tail -1 "$AN_LOG" | jq -r '"\(.output_tokens) \(.usage_last_message_id) \(.usage_anon_after)"')"
printf '%s\n' '{"type":"assistant","message":{"id":"m2","stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":7,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' >> "$AN_T"
run_sut "$SANDBOX/an.json" >/dev/null
assert_eq "case24i … so the resume counts m2 only — neither m1 nor the id-less line again (OUTPUT 108, not 209 or 109)" "OUTPUT=108" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$AN_SID" --root "$SANDBOX" | grep -oE 'OUTPUT=[0-9]+')"
# … and a transcript with no message.id at all resumes by position (5, then + 3 → 8, not 13).
NI_SID="fixture-token-ledger-transcript-noid-001"; NI_T="$SANDBOX/subagents/agent-ni001.jsonl"
printf '%s\n' '{"type":"assistant","message":{"stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":5,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$NI_T"
tu_payload "$NI_T" "$NI_SID" ni001 > "$SANDBOX/ni.json"
run_sut "$SANDBOX/ni.json" >/dev/null
printf '%s\n' '{"type":"assistant","message":{"stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":3,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' >> "$NI_T"
run_sut "$SANDBOX/ni.json" >/dev/null
assert_eq "case24i a transcript with no message.id at all resumes by position too" "OUTPUT=8 EVENTS=2" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$NI_SID" --root "$SANDBOX" | grep -oE '(OUTPUT|EVENTS)=[0-9]+' | tr '\n' ' ' | sed 's/ $//')"
# 24j: N concurrent firings of ONE transcript completion, each seeing a DIFFERENT ts (a `date`
# shim per firing), so no two lines can be byte-identical — only the watermark read under the
# lock can keep the transcript from being summed more than once.
CC_N=6
CC_SID="fixture-token-ledger-transcript-concurrent-001"; CC_T="$SANDBOX/subagents/agent-cc001.jsonl"
CC_LOG="$SANDBOX/.supervisor/logs/${CC_SID}.jsonl"
printf '%s\n' '{"type":"assistant","message":{"id":"c1","stop_reason":"tool_use","usage":{"input_tokens":4,"output_tokens":40,"cache_read_input_tokens":400,"cache_creation_input_tokens":0}}}' \
  '{"type":"assistant","message":{"id":"c2","stop_reason":"end_turn","usage":{"input_tokens":2,"output_tokens":20,"cache_read_input_tokens":200,"cache_creation_input_tokens":0}}}' > "$CC_T"
tu_payload "$CC_T" "$CC_SID" cc001 > "$SANDBOX/cc.json"
cc_i=0
while [ "$cc_i" -lt "$CC_N" ]; do
  mkdir -p "$SANDBOX/datebin-$cc_i"
  printf '#!/bin/sh\necho 2026-01-01T00:00:0%sZ\n' "$cc_i" > "$SANDBOX/datebin-$cc_i/date"
  chmod +x "$SANDBOX/datebin-$cc_i/date"
  cc_i=$((cc_i + 1))
done
cc_i=0
while [ "$cc_i" -lt "$CC_N" ]; do
  ( cd "$SANDBOX" && PATH="$SANDBOX/datebin-$cc_i:$PATH" env -u LOOMWRIGHT_ORIENTATION_SOURCE -u LOOMWRIGHT_SHARED_PREFIX \
      -u LOOMWRIGHT_ADVISORY_TOTAL_BYTES -u LOOMWRIGHT_AGENT_TYPE bash "$SUT" < "$SANDBOX/cc.json" >/dev/null 2>&1 ) &
  cc_i=$((cc_i + 1))
done
wait
assert_eq "case24j $CC_N concurrent firings with differing ts sum the transcript exactly ONCE, in ONE line" "INPUT=6 OUTPUT=60 CACHE_READ=600 CACHE_CREATE=0 TOTAL=666 EVENTS=1" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$CC_SID" --root "$SANDBOX")"
if [ -e "$CC_LOG.lock" ]; then no "case24j the lock handed from the python step to the shell is released — $CC_LOG.lock remains"
else ok "case24j the lock handed from the python step to the shell is released — no .lock left behind"; fi


echo "== 25. take_log_lock's two failure branches: a held lock times out, a stale lock is broken =="
# Case 24j pins only the happy hand-off. These are the two directions every failure goes, and both
# must still append exactly one line and exit 0 (the always-exit-0 invariant).
# 25a TIMEOUT: a live (fresh) lock held by someone else. The python step waits its bound
# (LOCK_WAIT_TRIES x LOCK_WAIT_S), returns "timeout", hands NOTHING over, and the shell skips its own
# wait (PY_LOCK=timeout) and appends unguarded — and must NOT remove a lock it never took.
LK_T="$SANDBOX/subagents/agent-lk001.jsonl"
printf '%s\n' '{"type":"assistant","message":{"id":"k1","stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":2,"cache_read_input_tokens":3,"cache_creation_input_tokens":4}}}' > "$LK_T"
LK_SID="fixture-token-ledger-lock-timeout-001"; LK_LOG="$SANDBOX/.supervisor/logs/${LK_SID}.jsonl"
mkdir -p "$SANDBOX/.supervisor/logs"; rm -rf "$LK_LOG.lock"; : > "$LK_LOG.lock"
tu_payload "$LK_T" "$LK_SID" lk001 > "$SANDBOX/lk.json"
OUT25A="$(run_sut "$SANDBOX/lk.json")"
assert_eq "case25a a held lock: exit 0" "0" "$(printf '%s\n' "$OUT25A" | grep '^RC=' | tail -1 | cut -d= -f2)"
assert_eq "case25a … the wait times out and the line is appended UNGUARDED (one transcript line, not silence)" \
  "1 transcript" "$(wc -l < "$LK_LOG" 2>/dev/null | tr -d ' ') $(jq -r '.usage_source' "$LK_LOG" 2>/dev/null)"
if [ -f "$LK_LOG.lock" ]; then ok "case25a … and the other holder's lock is left in place (a timed-out wait owns nothing)"
else no "case25a … the other holder's lock was removed — a timed-out wait adopted or broke a live lock"; fi
rm -rf "$LK_LOG.lock"
# 25b STALE: a lock older than LOCK_STALE_S (a holder that died). The python step breaks it, takes
# the lock, hands it to the shell, and the shell releases it after its append — nothing left behind.
LS_SID="fixture-token-ledger-lock-stale-001"; LS_LOG="$SANDBOX/.supervisor/logs/${LS_SID}.jsonl"
rm -rf "$LS_LOG.lock"; : > "$LS_LOG.lock"; touch -t 202601010000 "$LS_LOG.lock"
# Its OWN transcript (agent-ls001.jsonl): the emitter sums a transcript only when the basename
# names this payload's agent_id (case 28) — reusing 25a's agent-lk001.jsonl here would be foreign.
LS_T="$SANDBOX/subagents/agent-ls001.jsonl"; cp "$LK_T" "$LS_T"
tu_payload "$LS_T" "$LS_SID" ls001 > "$SANDBOX/ls.json"
OUT25B="$(run_sut "$SANDBOX/ls.json")"
assert_eq "case25b a stale lock: exit 0, one transcript line" "0 1 transcript" \
  "$(printf '%s\n' "$OUT25B" | grep '^RC=' | tail -1 | cut -d= -f2) $(wc -l < "$LS_LOG" 2>/dev/null | tr -d ' ') $(jq -r '.usage_source' "$LS_LOG" 2>/dev/null)"
if [ -e "$LS_LOG.lock" ]; then no "case25b the stale lock was not broken (or the taken lock not released) — $LS_LOG.lock remains"
else ok "case25b … the stale lock is broken, taken, handed over and released — no .lock left behind"; fi
# 25c A DIRECTORY is the lock an older build leaves. It reads as held and ages out the same way.
LD_SID="fixture-token-ledger-lock-legacy-dir-001"; LD_LOG="$SANDBOX/.supervisor/logs/${LD_SID}.jsonl"
rm -rf "$LD_LOG.lock"; mkdir "$LD_LOG.lock"; touch -t 202601010000 "$LD_LOG.lock"
LD_T="$SANDBOX/subagents/agent-ld001.jsonl"; cp "$LK_T" "$LD_T"
tu_payload "$LD_T" "$LD_SID" ld001 > "$SANDBOX/ld.json"
run_sut "$SANDBOX/ld.json" >/dev/null
assert_eq "case25c a stale lock DIRECTORY from an older build: python step breaks it, one transcript line, nothing left" \
  "1 transcript no" "$(wc -l < "$LD_LOG" 2>/dev/null | tr -d ' ') $(jq -r '.usage_source' "$LD_LOG" 2>/dev/null) $([ -e "$LD_LOG.lock" ] && echo yes || echo no)"
SD_SID="fixture-token-ledger-lock-legacy-dir-002"; SD_LOG="$SANDBOX/.supervisor/logs/${SD_SID}.jsonl"
rm -rf "$SD_LOG.lock"; mkdir "$SD_LOG.lock"; touch -t 202601010000 "$SD_LOG.lock"
printf 'SSSSSSSS' > "$SANDBOX/sd-tp.jsonl"
jq -n --arg tp "$SANDBOX/sd-tp.jsonl" --arg sid "$SD_SID" '{session_id: $sid, transcript_path: $tp}' > "$SANDBOX/sd.json"
run_sut "$SANDBOX/sd.json" >/dev/null
assert_eq "case25c … and the shell's own wait breaks one too: one line, nothing left" \
  "1 no" "$(wc -l < "$SD_LOG" 2>/dev/null | tr -d ' ') $([ -e "$SD_LOG.lock" ] && echo yes || echo no)"

echo "== 25x. the lock under the two ways it failed on CI: a false win, and a slow holder =="
# Both were measured on a GitHub runner by a throwaway probe (the changelog entry has the numbers).
# 25d THE FALSE WIN. uutils mkdir, ubuntu-latest's default, exits 0 when mkdir(2) returned EEXIST and
# the path is a directory, so two racers can both hold a mkdir "lock". That is timing dependent on a
# real uutils and absent on BSD and GNU, so the shim below exits 0 every time the directory exists:
# the worst case of the same behaviour, on every platform. The control puts the `mkdir` command back
# as the primitive and the duplicate returns, which also proves the shim bites.
FW_BIN="$SANDBOX/false-win-bin"; mkdir -p "$FW_BIN"
printf '#!/bin/sh\n"%s" "$@" 2>/dev/null && exit 0\nfor a in "$@"; do l="$a"; done\n[ -d "$l" ] && exit 0\nexit 1\n' "$(command -v mkdir)" > "$FW_BIN/mkdir"
chmod +x "$FW_BIN/mkdir"
# The control is a BARRIER, not a race: each racer, once past the lock and after its tail read, counts
# itself into "$_lock.readers" and waits (bounded, 30 s) until two have. Two count in only when both
# are inside the section at once — which a false win allows and a working lock never does — so both
# read the seed and both append, however late the second one starts on a loaded machine. Before this,
# a second racer that started after the first had appended read that line, deduplicated, and the
# control saw 2. Only the control carries the barrier; the guarded case runs the plain section.
sed -e 's#^  if ( set -C; : > "$_lock" ) 2>/dev/null; then#  if mkdir "$_lock" 2>/dev/null; then#' \
  -e 's#^  _last_line="$(tail -1 "$LOG_FILE" 2>/dev/null || true)"#&; printf . >> "$_lock.readers"; _b=0; while [ "$(cat "$_lock.readers" 2>/dev/null | wc -c | tr -d " ")" -lt 2 ] \&\& [ "$_b" -lt 600 ]; do sleep 0.05; _b=$((_b + 1)); done#' \
  "$CONC_DIR/widened-locked.sh" > "$CONC_DIR/mkdir-primitive.sh" 2>/dev/null
# 25e THE SLOW HOLDER. The section is stalled past the wait the emitter used to have (20 x 50ms in the
# shell, 40 x 50ms in the python step). A waiter that gave up then read the log before the holder had
# appended, and appended too. Each control restores only the old bound, and the duplicate returns.
# The stall is counted in the WAITER'S TRIES, not in seconds: every failed try (shell loop or python
# loop) adds one byte to "$_lock.tries", and the lock holder (only it: a waiter that gave up runs the
# same line unguarded and must not stall), right after its tail read, waits (bounded,
# 30 s) until the waiter has made 41 tries — one past the old python bound, so past both old bounds —
# or until the log holds a second line (a waiter that gave up and appended). A waiter on the new
# 200-try bound reaches 41 and then gets the lock after the holder: ONE line. A waiter on an old bound
# stops at 20 or 40, appends unguarded, and the holder appends too: the duplicate. Before this the
# holder slept 2.6 s against a 2 s wait, and on a loaded machine the waiter's 40 sleeps outlasted the
# 2.6 s, so the control read 2 instead of 3 (case25f on a wave build, 2026-12-11).
sed -e 's#^  _last_line="$(tail -1 "$LOG_FILE" 2>/dev/null || true)"#&; _b=0; while [ -n "$_have_lock" ] \&\& [ "$(cat "$_lock.tries" 2>/dev/null | wc -c | tr -d " ")" -lt 41 ] \&\& [ "$(wc -l < "$LOG_FILE" | tr -d " ")" -lt 2 ] \&\& [ "$_b" -lt 600 ]; do sleep 0.05; _b=$((_b + 1)); done#' \
  -e 's#^  sleep 0.05 2>/dev/null || true$#  printf . >> "$_lock.tries"; &#' \
  -e 's#^        time.sleep(LOCK_WAIT_S)$#        open(lock_path + ".tries", "a").write("."); time.sleep(LOCK_WAIT_S)#' \
  "$SUT" > "$CONC_DIR/stalled.sh" 2>/dev/null
sed 's#^_lock_wait_tries=200 #_lock_wait_tries=20 #' "$CONC_DIR/stalled.sh" > "$CONC_DIR/stalled-old-shell.sh" 2>/dev/null
sed 's#^LOCK_WAIT_TRIES = 200 #LOCK_WAIT_TRIES = 40 #' "$CONC_DIR/stalled.sh" > "$CONC_DIR/stalled-old-python.sh" 2>/dev/null
# Every injection must have landed, or the barrier is missing and the cases measure the clock again.
for _inj in 'cat "$_lock.tries"' 'printf . >> "$_lock.tries"' 'lock_path + ".tries"'; do
  grep -qF -- "$_inj" "$CONC_DIR/stalled.sh" 2>/dev/null || : > "$CONC_DIR/stalled.sh"
done
grep -qF -- '_lock.readers' "$CONC_DIR/mkdir-primitive.sh" 2>/dev/null || : > "$CONC_DIR/mkdir-primitive.sh"
LK_STAGED=1
for _pair in "mkdir-primitive widened-locked" "stalled-old-shell stalled" "stalled-old-python stalled"; do
  set -- $_pair
  [ -s "$CONC_DIR/$1.sh" ] && ! cmp -s "$CONC_DIR/$1.sh" "$CONC_DIR/$2.sh" && bash -n "$CONC_DIR/$1.sh" 2>/dev/null || LK_STAGED=0
done
if [ "$LK_STAGED" != "1" ] || cmp -s "$CONC_DIR/stalled.sh" "$SUT"; then
  no "case25d/e could not stage the lock variants — these cases prove nothing"
else
  lk_py_run() { # lk_py_run <script> <session-id> -> line count INCLUDING the seed, via the python step's lock
    local script="$1" sid="$2" tr="$SANDBOX/subagents/agent-$2.jsonl"
    printf '%s\n' '{"type":"assistant","message":{"id":"p1","stop_reason":"end_turn","usage":{"input_tokens":1,"output_tokens":2,"cache_read_input_tokens":3,"cache_creation_input_tokens":4}}}' > "$tr"
    tu_payload "$tr" "$sid" "$sid" > "$SANDBOX/lkpy-$sid.json"
    printf '%s\n' '{"event":"seed-so-the-guard-block-is-reached"}' > "$SANDBOX/.supervisor/logs/$sid.jsonl"
    ( cd "$SANDBOX" && bash "$script" < "$SANDBOX/lkpy-$sid.json" >/dev/null 2>&1 ) &
    ( cd "$SANDBOX" && bash "$script" < "$SANDBOX/lkpy-$sid.json" >/dev/null 2>&1 ) &
    wait
    wc -l < "$SANDBOX/.supervisor/logs/$sid.jsonl" 2>/dev/null | tr -d ' '
  }
  assert_eq "case25d a mkdir that lets two racers win: two firings still append exactly ONE line (seed + 1 = 2)" "2" \
    "$(PATH="$FW_BIN:$PATH" conc_run "$CONC_DIR/widened-locked.sh" "fixture-lock-false-win-001")"
  assert_eq "case25d MUTATION CONTROL: with the mkdir command as the primitive, the same pair appends TWO (seed + 2 = 3)" "3" \
    "$(PATH="$FW_BIN:$PATH" conc_run "$CONC_DIR/mkdir-primitive.sh" "fixture-lock-false-win-002")"
  assert_eq "case25e a holder stalled past the old shell budget: the waiter outlasts it, ONE line (seed + 1 = 2)" "2" \
    "$(conc_run "$CONC_DIR/stalled.sh" "fixture-lock-stall-shell-001")"
  assert_eq "case25e MUTATION CONTROL: with the old 20 x 50ms bound, the waiter gives up and duplicates (seed + 2 = 3)" "3" \
    "$(conc_run "$CONC_DIR/stalled-old-shell.sh" "fixture-lock-stall-shell-002")"
  assert_eq "case25f the same stall on the python step's lock: the waiter reads the watermark after the holder, ONE line (seed + 1 = 2)" "2" \
    "$(lk_py_run "$CONC_DIR/stalled.sh" "lkpy001")"
  assert_eq "case25f MUTATION CONTROL: with the old 40 x 50ms bound, the python waiter gives up and duplicates (seed + 2 = 3)" "3" \
    "$(lk_py_run "$CONC_DIR/stalled-old-python.sh" "lkpy002")"
fi
# 25g A LOG DIR THAT CANNOT BE WRITTEN spends none of the wait: no wait can help, and every firing of a
# fourteen-way fan-out would otherwise burn the whole bound for an append that fails silently anyway.
if [ "$(id -u)" != 0 ]; then
  RO_SB="$SANDBOX/readonly"; mkdir -p "$RO_SB/.supervisor/logs"; chmod 555 "$RO_SB/.supervisor/logs"
  printf 'RRRRRRRR' > "$RO_SB/tp.jsonl"
  jq -n --arg tp "$RO_SB/tp.jsonl" '{session_id: "fixture-lock-readonly-001", transcript_path: $tp}' > "$RO_SB/p.json"
  RO_START=$SECONDS
  ( cd "$RO_SB" && bash "$SUT" < "$RO_SB/p.json" >/dev/null 2>&1 ); RO_RC=$?
  RO_SECS=$((SECONDS - RO_START))
  chmod 755 "$RO_SB/.supervisor/logs"
  assert_eq "case25g an unwritable log dir: exit 0" "0" "$RO_RC"
  if [ "$RO_SECS" -lt 5 ]; then ok "case25g … and it did not spend the ~10s wait (${RO_SECS}s)"
  else no "case25g an unwritable log dir spent the lock wait (${RO_SECS}s)"; fi
fi

echo "== 26. hooks.json: every agent this plugin ships runs THIS emitter on its own matcher =="
# The ledger is only as complete as its registrations: `loomwright:worker` — the largest spender —
# had none, so --max-tokens and lane-status --tokens never saw worker spend. The set of agents is
# read from agents/*.md frontmatter `name:`, never restated here.
HOOKS_JSON="$SCRIPT_DIR/../hooks/hooks.json"
_stop_entries="$(jq -c '.hooks.SubagentStop' "$HOOKS_JSON" 2>/dev/null)"
for _af in "$SCRIPT_DIR"/../agents/*.md; do
  [ -f "$_af" ] || continue
  _an="$(sed -n 's/^name:[[:space:]]*//p' "$_af" | head -1)"
  [ -n "$_an" ] || { no "case26 no frontmatter name in $_af"; continue; }
  _cmds="$(printf '%s' "$_stop_entries" | jq -r --arg m "$_an" '.[] | select(.matcher == $m) | .hooks[].command // empty' 2>/dev/null)"
  case "$_cmds" in
    *'/scripts/emit-token-ledger.sh" || true'*) ok "case26 $_an runs emit-token-ledger.sh (fail-safe, || true)" ;;
    *) no "case26 $_an has no matcher running emit-token-ledger.sh — its spend is never ledgered" ;;
  esac
done
# The worker leaf keeps its validator FIRST and the ledger AFTER emit-progress-event.sh in the same
# command — appending the ledger must not reorder or merge the blocking validator's leaf.
_wk="$(printf '%s' "$_stop_entries" | jq -r '.[] | select(.matcher == "loomwright:worker") | [.hooks[].command] | join("\n")' 2>/dev/null)"
case "$_wk" in
  'python3 "'*'/scripts/validate-worker-result.py" || true'*emit-progress-event.sh*emit-token-ledger.sh*)
    ok "case26w loomwright:worker: validator leaf first and alone, then progress event, then the ledger" ;;
  *) no "case26w loomwright:worker leaf order changed: $_wk" ;;
esac

echo "== 27. the watermark is read BACKWARDS from EOF — same answer as the old forward scan =="
# 27a: the SUT's own functions, lifted out of its inline python program (the text between
# `python3 -c '` and the closing `'`) with ast — imports, function defs and UPPER_CASE constants
# only, so none of the program's top-level code runs — compared against a verbatim copy of the
# forward scan it replaced.
# Written to a file first, never a heredoc inside $(...): bash 3.2 mis-parses quotes in one.
cat > "$SANDBOX/watermark-eq.py" <<'PYEOF'
import ast, json, os, random, sys, tempfile

src = open(os.environ["SUT_PATH"], encoding="utf-8").read().split("\n")
start = next(i for i, l in enumerate(src) if l.rstrip().endswith("python3 -c '")) + 1
end = next(i for i in range(start, len(src)) if src[i].startswith("'"))
tree = ast.parse("\n".join(src[start:end]))
keep = [n for n in tree.body if isinstance(n, (ast.Import, ast.ImportFrom, ast.FunctionDef))
        or (isinstance(n, ast.Assign) and all(isinstance(t, ast.Name) and t.id.lstrip("_").isupper()
                                              for t in n.targets))]
ns = {}
exec(compile(ast.Module(body=keep, type_ignores=[]), "sut", "exec"), ns)
new = ns["last_counted_mark"]
REAL_CHUNK = ns["MARK_CHUNK_BYTES"]

def _usage_int(val):
    if isinstance(val, bool) or not isinstance(val, int) or val < 0:
        return 0
    return val

def old(log_path, agent_id):
    # VERBATIM the forward scan last_counted_mark used before the backward read.
    if not agent_id or not log_path:
        return None
    last = None
    try:
        with open(log_path, "r", encoding="utf-8", errors="replace") as fh:
            for raw in fh:
                if agent_id not in raw or "\"usage_source\"" not in raw:
                    continue
                try:
                    obj = json.loads(raw)
                except Exception:
                    continue
                if not (isinstance(obj, dict) and obj.get("event") == "token_ledger"
                        and obj.get("usage_source") == "transcript"
                        and obj.get("agent_id") == agent_id):
                    continue
                mid = obj.get("usage_last_message_id")
                mid = mid if isinstance(mid, str) and mid else None
                after = _usage_int(obj.get("usage_anon_after"))
                if mid is not None or after > 0:
                    last = (mid, after)
    except OSError:
        return None
    return last

def L(aid, **kw):
    d = {"event": "token_ledger", "session_id": "s", "agent_id": aid, "usage_source": "transcript"}
    d.update(kw)
    return json.dumps(d).encode()

def foreign(i, pad=150):
    return L("other%d" % (i % 7), usage_last_message_id="x%d" % i, pad="p" * pad)

T = "aX"
POOL = [
    L(T, usage_last_message_id="m_new", usage_anon_after=2),
    L(T, usage_last_message_id="m_legacy"),                    # legacy: id, no usage_anon_after
    L(T, usage_anon_after=3),                                  # id-less position
    L(T),                                                      # legacy, no position: never shadows
    L(T, usage_last_message_id="", usage_anon_after=0),        # empty id, zero after: no position
    L(T, usage_last_message_id="m_neg", usage_anon_after=-4),  # negative after counts 0
    L(T + "0", usage_last_message_id="m_superstring"),         # agent id contains T: substring hit, not a match
    json.dumps({"event": "token_ledger", "agent_id": T, "proxy": True, "token_proxy_transcript_bytes": 9}).encode(),
    json.dumps({"event": "token_ledger", "agent_id": T, "usage_source": "payload", "usage_last_message_id": "m_payload"}).encode(),
    json.dumps({"event": "subtask_complete", "agent_id": T, "usage_source": "transcript", "usage_last_message_id": "m_ev"}).encode(),
    b'{"event":"token_ledger","agent_id":"aX","usage_source":"transcript","usage_last_message_id":"m_trunc"',  # malformed
    b'\xef\xbb\xbf' + L(T, usage_last_message_id="m_bom"),    # BOM: json.loads rejects it
    L(T, usage_last_message_id="m_\u00e9"),                    # non-ASCII id (escaped by json)
    b'{"event":"token_ledger","agent_id":"aX","usage_source":"transcript","usage_last_message_id":"m_\xff\xfe"}',  # invalid utf-8 -> U+FFFD
    b'{"event":"token_ledger",\r"agent_id":"aX","usage_source":"transcript","usage_last_message_id":"m_cr_ws"}',  # \r splits it
    b"not json at all aX \"usage_source\"",
    b"",
    foreign(1), foreign(2, 10), foreign(3, 3000),
]

def write(path, lines, terms, final_term):
    with open(path, "wb") as fh:
        for i, ln in enumerate(lines):
            fh.write(ln)
            if i < len(lines) - 1:
                fh.write(terms[i])
            else:
                fh.write(final_term)

fails, checks = [], 0
tmp = tempfile.mkdtemp()

def check(label, path, chunks=(None, 1, 2, 3, 7, 64), aid=T):
    global checks
    want = old(path, aid)
    for c in chunks:
        ns["MARK_CHUNK_BYTES"] = REAL_CHUNK if c is None else c
        got = new(path, aid)
        checks += 1
        if got != want:
            fails.append("%s chunk=%s: forward=%r backward=%r" % (label, c or REAL_CHUNK, want, got))
    ns["MARK_CHUNK_BYTES"] = REAL_CHUNK
    return want

p = os.path.join(tmp, "log.jsonl")
# (a) the match far from EOF behind many other agents' lines — ~5,000 lines, many chunks.
lines = [L(T, usage_last_message_id="m_far", usage_anon_after=1)] + [foreign(i) for i in range(5000)]
write(p, lines, [b"\n"] * len(lines), b"\n")
w = check("far-from-EOF", p, chunks=(None, 4096))
if w != ("m_far", 1):
    fails.append("far-from-EOF fixture returned %r, expected the seeded mark" % (w,))
# (a2) the newest of SEVERAL marks wins, with a position-less legacy line AFTER it that must not shadow it.
lines = [L(T, usage_last_message_id="m_old")] + [foreign(i) for i in range(800)] \
    + [L(T, usage_last_message_id="m_newest")] + [foreign(i) for i in range(800)] + [L(T)]
write(p, lines, [b"\n"] * len(lines), b"")
w = check("newest-wins+legacy-no-position", p, chunks=(None, 4096))
if w != ("m_newest", 0):
    fails.append("newest-wins fixture returned %r, expected ('m_newest', 0)" % (w,))
# (b) a match line straddling the real 64 KiB chunk boundary (the boundary is counted from EOF).
target = L(T, usage_last_message_id="m_straddle", pad="s" * 2000)
filler = foreign(9, REAL_CHUNK - 1000)          # one line ~64 KiB - 1 KiB after the target
write(p, [foreign(1), target, filler], [b"\n", b"\n"], b"\n")
size = os.path.getsize(p)
t_start = len(foreign(1)) + 1
boundary = size - REAL_CHUNK
if not (t_start < boundary < t_start + len(target)):
    fails.append("straddle fixture does not straddle: target [%d,%d) boundary %d" % (t_start, t_start + len(target), boundary))
w = check("straddle-64KiB", p, chunks=(None,))
if w != ("m_straddle", 0):
    fails.append("straddle fixture returned %r" % (w,))
# (c) no trailing newline — the match is the unterminated last line, and the last line otherwise.
write(p, [foreign(1), L(T, usage_last_message_id="m_eof")], [b"\n"], b"")
check("no-trailing-newline/match", p)
write(p, [L(T, usage_last_message_id="m_first"), foreign(1)], [b"\n"], b"")
check("no-trailing-newline/foreign", p)
# (d) malformed / CRLF / lone-\r / invalid-UTF-8 / BOM lines interleaved — every POOL kind, each
# as the last match candidate, under each terminator.
for i, ln in enumerate(POOL):
    for term in (b"\n", b"\r\n", b"\r"):
        for fin in (b"", b"\n", b"\r\n", b"\r"):
            write(p, [L(T, usage_last_message_id="m_base"), foreign(4), ln], [term, term], fin)
            check("pool[%d] term=%r fin=%r" % (i, term, fin), p)
# (e) degenerate files: empty, only newlines, absent.
for body in (b"", b"\n", b"\n\n\r\n", b"\r"):
    with open(p, "wb") as fh:
        fh.write(body)
    check("degenerate %r" % body, p)
missing = os.path.join(tmp, "absent.jsonl")
if new(missing, T) is not None or old(missing, T) is not None:
    fails.append("absent log is not None on both sides")
checks += 1
# (f) agent ids the byte prefilter must NOT be applied to (non-ASCII), incl. one that only an
# errors=replace decode produces: bytes "a\xff" decode to "a\ufffd", which the forward scan matches.
for aid, raw in (("a\u00e9", json.dumps({"event": "token_ledger", "agent_id": "a\u00e9", "usage_source": "transcript",
                                       "usage_last_message_id": "m_nonascii"}, ensure_ascii=False).encode()),
                 ("a\ufffd", b'{"event":"token_ledger","agent_id":"a\xff","usage_source":"transcript","usage_last_message_id":"m_repl"}')):
    for fin in (b"", b"\n"):
        write(p, [raw] + [foreign(i) for i in range(300)], [b"\n"] * 301, fin)
        w = check("non-ascii agent %r fin=%r" % (aid, fin), p, chunks=(None, 1, 5, 4096), aid=aid)
        if w is None:
            fails.append("non-ascii agent %r fixture: the forward scan found no mark (vacuous)" % aid)
# seeded fuzz over the pool, random terminators, random chunk sizes.
rng = random.Random(24)
for n in range(400):
    k = rng.randint(1, 12)
    lines = [rng.choice(POOL) for _ in range(k)]
    terms = [rng.choice((b"\n", b"\r\n", b"\r", b"\n\n")) for _ in range(k)]
    write(p, lines, terms, rng.choice((b"", b"\n", b"\r\n", b"\r")))
    check("fuzz#%d" % n, p, chunks=(None, rng.randint(1, 40), rng.randint(41, 400)))

for f in fails[:20]:
    print("FAIL " + f)
print("CHECKS %d FAILS %d" % (checks, len(fails)))
PYEOF
_eq_out="$(SUT_PATH="$SUT" python3 "$SANDBOX/watermark-eq.py" 2>&1)"
_eq_checks="$(printf '%s\n' "$_eq_out" | sed -n 's/^CHECKS \([0-9]*\) FAILS \([0-9]*\)$/\1 \2/p')"
case "$_eq_checks" in
  *' 0')
    if [ "${_eq_checks%% *}" -ge 1000 ]; then
      ok "case27a backward watermark read == forward scan on ${_eq_checks%% *} fixture x chunk-size checks (far from EOF, 64 KiB straddle, no trailing newline, malformed/CRLF/lone-CR/invalid-UTF-8, legacy shapes, fuzz)"
    else
      no "case27a the equivalence harness ran only ${_eq_checks%% *} checks — vacuous"
    fi ;;
  *) no "case27a backward watermark read DIFFERS from the forward scan: $(printf '%s' "$_eq_out" | head -8 | tr '\n' ' ')" ;;
esac
# 27b end to end: a watermark 3,000 foreign lines from EOF still keeps the resume from recounting.
FE_SID="fixture-token-ledger-watermark-far-001"; FE_T="$SANDBOX/subagents/agent-fe001.jsonl"
FE_LOG="$SANDBOX/.supervisor/logs/${FE_SID}.jsonl"; mkdir -p "$SANDBOX/.supervisor/logs"
printf '%s\n' '{"type":"assistant","message":{"id":"f1","stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":500,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' \
  '{"type":"assistant","message":{"id":"f2","stop_reason":"end_turn","usage":{"input_tokens":0,"output_tokens":9,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}' > "$FE_T"
{
  printf '{"event":"token_ledger","session_id":"%s","agent_id":"fe001","usage_source":"transcript","proxy":false,"output_tokens":500,"usage_messages":1,"usage_last_message_id":"f1","usage_anon_after":0}\n' "$FE_SID"
  awk -v sid="$FE_SID" 'BEGIN { for (i = 0; i < 3000; i++) printf "{\"event\":\"token_ledger\",\"session_id\":\"%s\",\"agent_id\":\"other%d\",\"usage_source\":\"transcript\",\"usage_last_message_id\":\"o%d\",\"output_tokens\":0}\n", sid, i % 5, i }'
} > "$FE_LOG"
tu_payload "$FE_T" "$FE_SID" fe001 > "$SANDBOX/fe.json"
OUT27B="$(run_sut "$SANDBOX/fe.json")"
assert_eq "case27b a watermark 3,000 lines from EOF: exit 0, the resume counts f2 only" "0 9 1 f2" \
  "$(printf '%s\n' "$OUT27B" | grep '^RC=' | tail -1 | cut -d= -f2) $(tail -1 "$FE_LOG" | jq -r '"\(.output_tokens) \(.usage_messages) \(.usage_last_message_id)"')"

# Case 28 — the transcript is summed ONLY when it is this agent's own: its basename is
# agent-<agent_id>.jsonl for the payload's agent_id (the same test that sets
# agent_scope "subagent"). Anything else takes the proxy line (0 tokens), never another
# transcript's usage. Follow-ups 2f32897a (no agent_id ⇒ no watermark key ⇒ every repeat
# stop re-summed the whole transcript) and 3200c62f (a foreign path booked another agent's
# real tokens to this agent) — one gate closes both.
ID_U='{"type":"assistant","message":{"id":"g1","stop_reason":"end_turn","usage":{"input_tokens":3,"output_tokens":11,"cache_read_input_tokens":5,"cache_creation_input_tokens":2}}}'
# 28a: no agent_id at all — two stops of the same completion must not count anything twice.
NA_SID="fixture-token-ledger-identity-noagent-001"; NA_T="$SANDBOX/subagents/agent-na001.jsonl"
printf '%s\n' "$ID_U" > "$NA_T"
tu_payload "$NA_T" "$NA_SID" na001 | jq 'del(.agent_id)' > "$SANDBOX/na.json"
run_sut "$SANDBOX/na.json" >/dev/null; run_sut "$SANDBOX/na.json" >/dev/null
assert_eq "case28a no agent_id ⇒ proxy lines only: two stops sum to TOTAL 0 (pre-gate: summed as real usage with no watermark key, TOTAL 21+)" "TOTAL=0 true false" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$NA_SID" --root "$SANDBOX" | grep -oE 'TOTAL=[0-9]+') $(tail -1 "$SANDBOX/.supervisor/logs/${NA_SID}.jsonl" | jq -r '"\(.proxy) \(has("usage_source"))"')"
# 28b: a path naming ANOTHER agent's transcript — its tokens are never booked to this agent.
FT_SID="fixture-token-ledger-identity-foreign-001"; FT_T="$SANDBOX/subagents/agent-someoneelse001.jsonl"
printf '%s\n' "$ID_U" > "$FT_T"
tu_payload "$FT_T" "$FT_SID" ft001 > "$SANDBOX/ft.json"
run_sut "$SANDBOX/ft.json" >/dev/null
assert_eq "case28b foreign transcript basename ⇒ proxy line, TOTAL 0, no agent_scope (pre-gate: TOTAL 21 booked to ft001)" "TOTAL=0 true null ft001" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$FT_SID" --root "$SANDBOX" | grep -oE 'TOTAL=[0-9]+') $(tail -1 "$SANDBOX/.supervisor/logs/${FT_SID}.jsonl" | jq -r '"\(.proxy) \(.agent_scope) \(.agent_id)"')"
# 28c: control — the agent's OWN transcript is still summed (the gate is not a blanket refusal).
OW_SID="fixture-token-ledger-identity-own-001"; OW_T="$SANDBOX/subagents/agent-ow001.jsonl"
printf '%s\n' "$ID_U" > "$OW_T"
tu_payload "$OW_T" "$OW_SID" ow001 > "$SANDBOX/ow.json"
run_sut "$SANDBOX/ow.json" >/dev/null
assert_eq "case28c own transcript basename ⇒ real usage, transcript-sourced, agent_scope subagent" "TOTAL=21 false transcript subagent" \
  "$(bash "$SCRIPT_DIR/read-token-ledger.sh" --session "$OW_SID" --root "$SANDBOX" | grep -oE 'TOTAL=[0-9]+') $(tail -1 "$SANDBOX/.supervisor/logs/${OW_SID}.jsonl" | jq -r '"\(.proxy) \(.usage_source) \(.agent_scope)"')"

echo ""
echo "RESULT  pass=$PASS_COUNT  fail=$FAIL_COUNT"
if [ "$FAIL_COUNT" -eq 0 ]; then
  exit 0
fi
exit 1
