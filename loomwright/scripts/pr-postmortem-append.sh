#!/usr/bin/env bash
# pr-postmortem-append.sh — the ONE writer of /pr-postmortem's trend line (skills/pr-postmortem/SKILL.md
# Step 5). Reads the gather script's JSON object on stdin and appends exactly one POSTMORTEM_RESULT line to
# .supervisor/postmortem/results.jsonl under the CURRENT directory. Fail-SAFE: it always exits 0.
#
#   bash pr-postmortem-gather.sh <pr> | bash pr-postmortem-append.sh \
#     --categories '<json array>' --self-heal-misses <n> --approach-challenges <n> \
#     --flow-stages '<json object>' --summary '<one line>'
#
# WHY A SCRIPT: the drain's postmortem session runs under a pinned headless permission regime
# (dispatch-pr-postmortem.sh PERMISSIONS: dontAsk + a fixed allowlist). The CLI never pre-approves a command
# line that carries a `$` — a `$(date …)` substitution, a `$VAR`, even a jq `$ts` inside single quotes — so the
# old inline snippet (`--arg ts "$(date …)"`, `printf '%s' "$GATHERED" | jq … '{ts: $ts, …}' >> …`) was denied
# there. Here the clock, the plugin version, the jq program and the `>>` live in one file the allowlist names,
# and the session's command line carries only literal values (live probe: fixtures/postmortem-allowlist-probe.json).
#
# OUTPUT (one stdout line): `pr-postmortem: trend line appended (<repo>#<n>)`, or
#   `pr-postmortem: trend append failed (best-effort) — <why>. Report above is complete.`  (nothing written)
#   `pr-postmortem: PR data unavailable (<reason>) — no trend line written.`             (gather said so)
#   `pr-postmortem: jq unavailable — skipping trend append (best-effort). Report above is complete.`
# Every value reaches the line through --arg / --argjson (injection-safe); repo, number and the provenance
# fields come from the gathered object by field access. A --categories / --flow-stages value that is not the
# JSON type named, or a count that is not a whole number, writes nothing.
# bash 3.2 / BSD safe.
set -u
say() { printf '%s\n' "$1"; }
fail() { say "pr-postmortem: trend append failed (best-effort) — $1. Report above is complete."; exit 0; }

command -v jq >/dev/null 2>&1 || { say "pr-postmortem: jq unavailable — skipping trend append (best-effort). Report above is complete."; exit 0; }

CATEGORIES=""; SHM=""; APC=""; FLOW=""; SUMMARY=""; SUMMARY_SET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --categories)          [ "$#" -ge 2 ] || fail "--categories needs a value"; CATEGORIES="$2"; shift 2 ;;
    --self-heal-misses)    [ "$#" -ge 2 ] || fail "--self-heal-misses needs a value"; SHM="$2"; shift 2 ;;
    --approach-challenges) [ "$#" -ge 2 ] || fail "--approach-challenges needs a value"; APC="$2"; shift 2 ;;
    --flow-stages)         [ "$#" -ge 2 ] || fail "--flow-stages needs a value"; FLOW="$2"; shift 2 ;;
    --summary)             [ "$#" -ge 2 ] || fail "--summary needs a value"; SUMMARY="$2"; SUMMARY_SET=1; shift 2 ;;
    *) fail "unknown argument: $1" ;;
  esac
done
# A count is 0, or digits with no leading zero: 007 is not a JSON number, so jq builds differ at --argjson
# (some refuse it, others read it as 7). Same leading-zero idea as holder_pid_ok in pr-claim.sh / run-lock.sh,
# but holder_pid_ok also refuses 0 and 1, which are valid counts here.
case "$SHM" in ''|*[!0-9]*|0?*) fail "--self-heal-misses must be a whole number" ;; esac
case "$APC" in ''|*[!0-9]*|0?*) fail "--approach-challenges must be a whole number" ;; esac
[ "$SUMMARY_SET" = 1 ] || fail "--summary is required"
jq -e 'type == "array"' >/dev/null 2>&1 <<<"$CATEGORIES" || fail "--categories is not a JSON array"
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$FLOW" || fail "--flow-stages is not a JSON object"

GATHERED="$(cat)"
jq -e 'type == "object"' >/dev/null 2>&1 <<<"$GATHERED" || fail "stdin is not the gather script's JSON object"
if jq -e 'has("status") and .status == "unavailable"' >/dev/null 2>&1 <<<"$GATHERED"; then
  say "pr-postmortem: PR data unavailable ($(jq -r '.reason // "unknown"' <<<"$GATHERED" 2>/dev/null)) — no trend line written."
  exit 0
fi

TS="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || TS=""
[ -n "$TS" ] || TS=unknown
MANIFEST="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd)/.claude-plugin/plugin.json"
VERSION="$(jq -r '.version // "unknown"' "$MANIFEST" 2>/dev/null)" || VERSION=""
[ -n "$VERSION" ] || VERSION=unknown

LINE="$(jq -c \
  --arg ts "$TS" \
  --argjson categories "$CATEGORIES" \
  --argjson self_heal_misses "$SHM" \
  --argjson approach_challenges "$APC" \
  --argjson flow_stages "$FLOW" \
  --arg summary "$SUMMARY" \
  --arg plugin_version "$VERSION" \
  '{
     schema_version: 1,
     ts: $ts,
     repo: .repo,
     number: .number,
     agent_generated_guess: .agent_generated_guess,
     review_rounds: .review_rounds,
     additions: .additions,
     deletions: .deletions,
     changed_files: .changed_files,
     categories: $categories,
     self_heal_misses: $self_heal_misses,
     approach_challenges: $approach_challenges,
     flow_stages: $flow_stages,
     summary: $summary,
     plugin_version: $plugin_version,
     pr_url: .pr_url,
     branch: .branch,
     changed_paths: .changed_paths,
     brief_path: null,
     job_path: null
   }' <<<"$GATHERED" 2>/dev/null)" || LINE=""
[ -n "$LINE" ] || fail "the trend line could not be built"
mkdir -p .supervisor/postmortem 2>/dev/null || fail "cannot create .supervisor/postmortem"
printf '%s\n' "$LINE" >> .supervisor/postmortem/results.jsonl 2>/dev/null || fail "cannot append to .supervisor/postmortem/results.jsonl"
say "pr-postmortem: trend line appended ($(jq -r '"\(.repo)#\(.number)"' <<<"$LINE" 2>/dev/null))"
exit 0
