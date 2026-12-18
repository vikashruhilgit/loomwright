#!/usr/bin/env bash
# test-usage-lib.sh — self-tests for usage-lib.sh, the one parser of a routed
# provider CLI's own usage report. Hermetic: it reads the committed Grok fixture
# (scripts/fixtures/provider-usage/grok-envelope-2026-12-18.json, rebuilt from
# the 2026-12-18 paid probe's scrubbed output) and scratch files; it runs no
# provider and needs no network.
#
# Covers: the fixture gives the exact measured record; an undeclared or unknown
# shape, a missing jq, an empty / non-JSON / non-object answer, and an answer with
# no `usage` object each give "unknown"; a malformed field is "unknown" alone; more
# than one model (or an unsafe model name) gives model "unknown"; the output is
# always one line of valid JSON.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hermetic-test-env.sh"
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURE="$HERE/../../fixtures/provider-usage/grok-envelope-2026-12-18.json"
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok: $1"; }
no() { fail=$((fail + 1)); echo "  FAIL: $1"; }
assert_eq() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1 (expected [$2] got [$3])"; fi; }
command -v jq >/dev/null 2>&1 || { echo "test-usage-lib.sh: jq is required"; echo "RESULT: 0 passed, 1 failed"; exit 1; }
[ -r "$FIXTURE" ] || { echo "test-usage-lib.sh: fixture missing: $FIXTURE"; echo "RESULT: 0 passed, 1 failed"; exit 1; }
# shellcheck source=usage-lib.sh
. "$HERE/usage-lib.sh"
JQ_BIN="$(command -v jq)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/loomwright-usage-lib-XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
answer() { printf '%s' "$2" > "$TMP/$1.json"; printf '%s' "$TMP/$1.json"; }

echo "==== F: the Grok fixture ===="
assert_eq "F the measured record" \
  '{"shape":"envelope_v1","model":"grok-4.7-build","input_tokens":4382,"output_tokens":29,"cache_read_input_tokens":10112,"cache_creation_input_tokens":0,"reasoning_tokens":28,"total_tokens":14523,"vendor_reported_cost_usd":0.013994}' \
  "$(usage_json_of envelope_v1 "$FIXTURE" "$JQ_BIN")"
assert_eq "F the provider entry declares the shape this fixture pins" 'envelope_v1' "$(bash -c '. "$1"; printf %s "$PROVIDER_USAGE_SHAPE"' _ "$HERE/provider-grok.sh")"

echo "==== N: nothing is guessed ===="
assert_eq "N no declared shape" '"unknown"' "$(usage_json_of "" "$FIXTURE" "$JQ_BIN")"
assert_eq "N a shape this file doesn't know" '"unknown"' "$(usage_json_of envelope_v9 "$FIXTURE" "$JQ_BIN")"
assert_eq "N no jq" '"unknown"' "$(usage_json_of envelope_v1 "$FIXTURE" "")"
assert_eq "N an empty answer" '"unknown"' "$(usage_json_of envelope_v1 "$(answer empty '')" "$JQ_BIN")"
assert_eq "N not JSON" '"unknown"' "$(usage_json_of envelope_v1 "$(answer text 'Error: not signed in')" "$JQ_BIN")"
assert_eq "N a JSON array" '"unknown"' "$(usage_json_of envelope_v1 "$(answer arr '[1,2]')" "$JQ_BIN")"
assert_eq "N no usage object" '"unknown"' "$(usage_json_of envelope_v1 "$(answer nouse '{"text":"ok","total_cost_usd":1}')" "$JQ_BIN")"
assert_eq "N a missing file" '"unknown"' "$(usage_json_of envelope_v1 "$TMP/absent.json" "$JQ_BIN")"
# Two JSON documents would be two lines; the caller writes this value into a JSON
# record, so anything but exactly one document is "unknown".
assert_eq "N two JSON documents" '"unknown"' "$(usage_json_of envelope_v1 "$(answer two '{"usage":{"input_tokens":1}}
{"usage":{"input_tokens":2}}')" "$JQ_BIN")"
assert_eq "N a JSON document then text" '"unknown"' "$(usage_json_of envelope_v1 "$(answer trail '{"usage":{"input_tokens":1}} done')" "$JQ_BIN")"

echo "==== M: a malformed field is unknown on its own ===="
M="$(usage_json_of envelope_v1 "$(answer m '{"usage":{"input_tokens":-1,"output_tokens":"29","total_tokens":7},"total_cost_usd":"0.1","modelUsage":{"a":{},"b":{}}}')" "$JQ_BIN")"
assert_eq "M negative and string counts are unknown, a good one is kept" 'unknown:unknown:7:unknown' "$(printf '%s' "$M" | jq -r '[.input_tokens,.output_tokens,.total_tokens,.reasoning_tokens]|join(":")')"
assert_eq "M a string cost is unknown" 'unknown' "$(printf '%s' "$M" | jq -r .vendor_reported_cost_usd)"
assert_eq "M two models is model unknown" 'unknown' "$(printf '%s' "$M" | jq -r .model)"
assert_eq "M an unsafe model name is unknown" 'unknown' "$(usage_json_of envelope_v1 "$(answer bad '{"usage":{},"modelUsage":{"$(rm -rf x)":{}}}')" "$JQ_BIN" | jq -r .model)"
assert_eq "M the output is one line of valid JSON" '1:ok' "$(printf '%s\n' "$M" | wc -l | tr -d ' '):$(printf '%s' "$M" | jq -e . >/dev/null 2>&1 && echo ok)"

echo ""
echo "RESULT: $pass passed, $fail failed"
[ "$fail" -eq 0 ] && exit 0 || exit 1
