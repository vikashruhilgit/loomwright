#!/usr/bin/env bash
# usage-lib.sh — the one parser of a routed provider CLI's own usage report.
# Sourced by lens-run.sh and write-run.sh; never run directly.
#
# A provider-table entry DECLARES the shape its CLI's JSON answer carries, as
# data, with `PROVIDER_USAGE_SHAPE=<shape>`; it never parses it itself. An entry
# that declares nothing, a shape this file doesn't know, a missing jq, or an
# answer that isn't one JSON object with a `usage` object all give the string
# "unknown": usage is never guessed and never "0" (D11 cost-honesty).
#
# SHAPES
#   envelope_v1 — verified on Grok Build CLI 0.9.x, 2026-12-18
#     (scripts/fixtures/provider-usage/grok-envelope-2026-12-18.json, from one
#     paid probe): top-level `usage.{input_tokens, output_tokens,
#     cache_read_input_tokens, cache_creation_input_tokens, reasoning_tokens,
#     total_tokens}`, `total_cost_usd`, and `modelUsage.<model>.{…}`.
#
# OUTPUT — usage_json_of prints ONE line: either the JSON string "unknown", or
#   {"shape": "envelope_v1",
#    "model": "<the one modelUsage key>" | "unknown",   # more than one model → "unknown"
#    "input_tokens": N | "unknown", "output_tokens": N | "unknown",
#    "cache_read_input_tokens": N | "unknown", "cache_creation_input_tokens": N | "unknown",
#    "reasoning_tokens": N | "unknown", "total_tokens": N | "unknown",
#    "vendor_reported_cost_usd": N | "unknown"}
#   Every count is a non-negative number as the CLI reported it, else "unknown"
#   for that field alone. Tokens are the measured spend (D24: limits are tokens,
#   never dollars). `vendor_reported_cost_usd` is the vendor's own figure, carried
#   as reported and labelled so: Loomwright never meters it, never limits on it,
#   and the run's own `cost` field stays "unknown".
#   Anything but exactly one JSON document in the answer is "unknown", so a
#   caller may write the line into a JSON record as it is (lens-run.sh and
#   write-run.sh do; they do not re-check it).
#
# Exit: always 0.

# usage_json_of <shape> <raw_stdout_file> <jq_bin>
usage_json_of() {
  local shape="${1:-}" raw="${2:-}" jq_bin="${3:-}" out=""
  if [ "$shape" = "envelope_v1" ] && [ -n "$jq_bin" ] && [ -s "$raw" ]; then
    # -s reads the whole answer as one array: exactly one JSON document, or
    # nothing (two documents, or a document then text, would be two lines or
    # a jq error — either way not the ONE line promised above).
    out="$("$jq_bin" -cs '
      def n: if type == "number" and . >= 0 then . else "unknown" end;
      if length != 1 then empty else .[0] end
      | if type == "object" and (.usage | type) == "object" then
        {shape: "envelope_v1",
         model: ((.modelUsage // null)
                 | if type == "object" and length == 1
                   then (keys[0] | if test("^[A-Za-z0-9._/@+:-]{1,128}$") then . else "unknown" end)
                   else "unknown" end),
         input_tokens: (.usage.input_tokens | n),
         output_tokens: (.usage.output_tokens | n),
         cache_read_input_tokens: (.usage.cache_read_input_tokens | n),
         cache_creation_input_tokens: (.usage.cache_creation_input_tokens | n),
         reasoning_tokens: (.usage.reasoning_tokens | n),
         total_tokens: (.usage.total_tokens | n),
         vendor_reported_cost_usd: (.total_cost_usd | n)}
      else empty end' "$raw" 2>/dev/null)"
  fi
  case "$out" in
    "{"*) printf '%s\n' "$out" ;;
    *) printf '"unknown"\n' ;;
  esac
  return 0
}
