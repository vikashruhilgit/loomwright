#!/usr/bin/env bash
# provider-usage-probe.sh — does a provider CLI's answer carry token usage? One-off evidence probe, not a
# plugin script (it ships nowhere; nothing runs it but a person).
#
# WHY: lens-run.sh and write-run.sh record a routed step's cost as "unknown" because no provider CLI was
# known to report usage. Grok's `--output-format json` (the format lens-run already asks for) may carry it.
# Only a recorded shape may become code, so this probe records the shape of ONE real answer.
#
# WHAT IT RUNS: exactly the call a routed read seat makes. It sources the provider's own
# `adapters/providers/provider-<name>.sh` and builds the argv with its `provider_build_argv` (for grok:
# `--no-auto-update --output-format json [-m <model>] -p <prompt>`), and starts it through the ONE shared
# launcher, `launch-provider-cli.sh`, in `isolated` mode (env scrubbed, a throwaway HOME holding only the
# provider's declared login files, its own process group, a hard timeout), from an empty throwaway cwd.
# The prompt is FIXED and carries no repo content: `Reply with exactly the word ok.`
#
# SPEND: by default it makes NO call: it prints the argv, the login files that would cross, the timeout,
# and stops. `--spend` makes the one model call. Nothing else in this file calls a model.
#
# WHAT IT PRINTS (and nothing else; the raw answer lives only in a mktemp dir removed on exit):
#   - exit status, whether the bound fired, stdout/stderr byte counts
#   - whether stdout is one JSON object, and its SHAPE: every leaf path with its JSON type
#   - numbers ONLY under a key that names usage (token, usage, cache, cost, input, output, prompt,
#     completion, reasoning, total), every other number as <number>; strings NEVER, only their length
#     (`<string len N>`), so no session id, request id, account or reply text can leak
#   - stderr: only whether it matches the provider's not-logged-in pattern
#
# USAGE
#   bash docs/evidence/provider-usage-probe.sh --provider <name>[:<model>] [--spend] [--timeout <secs>]
#
# Portability: bash 3.2 / BSD userland. Needs jq.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PDIR="$(cd "$HERE/../../loomwright/scripts/adapters/providers" && pwd)"
LAUNCHER="$PDIR/launch-provider-cli.sh"
JQ="${LOOMWRIGHT_JQ_BIN:-jq}"
PROBE_PROMPT='Reply with exactly the word ok.'

die() { printf 'provider-usage-probe: %s\n' "$1" >&2; exit 2; }

PROVIDER_ARG=""; SPEND=0; SECS=120
while [ $# -gt 0 ]; do
  case "$1" in
    --provider) [ $# -ge 2 ] || die "--provider needs a value"; PROVIDER_ARG="$2"; shift 2 ;;
    --spend) SPEND=1; shift ;;
    --timeout) [ $# -ge 2 ] || die "--timeout needs a value"; SECS="$2"; shift 2 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -n "$PROVIDER_ARG" ] || die "--provider is required"
case "$SECS" in ''|*[!0-9]*) die "--timeout must be a positive integer" ;; esac
[ "$SECS" -gt 0 ] || die "--timeout must be a positive integer"
NAME="${PROVIDER_ARG%%:*}"
MODEL=""
case "$PROVIDER_ARG" in *:*) MODEL="${PROVIDER_ARG#*:}" ;; esac
case "$NAME" in ""|*[!A-Za-z0-9_-]*) die "provider name must match [A-Za-z0-9_-]+" ;; esac
case "$MODEL" in *[!A-Za-z0-9._/@+:-]*) die "model has a character outside [A-Za-z0-9._/@+:-]" ;; esac
command -v "$JQ" >/dev/null 2>&1 || die "jq is required"
[ -r "$PDIR/provider-$NAME.sh" ] || die "no provider file $PDIR/provider-$NAME.sh"
[ -r "$LAUNCHER" ] || die "the shared launcher $LAUNCHER is missing"

# shellcheck disable=SC1090
. "$PDIR/provider-$NAME.sh"
declare -F provider_build_argv >/dev/null 2>&1 || die "provider-$NAME.sh declares no provider_build_argv"
CLI="${PROVIDER_CLI_NAME:-}"
[ -n "$CLI" ] || die "provider-$NAME.sh declares no PROVIDER_CLI_NAME"
PROMPT_CONTENT="$PROBE_PROMPT"
PROVIDER_ARGV=()
provider_build_argv

printf 'provider-usage-probe — provider %s (cli %s)%s\n' "$NAME" "$CLI" "${MODEL:+, model $MODEL}"
printf '  date: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '  cli on PATH: %s\n' "$(command -v "$CLI" >/dev/null 2>&1 && echo yes || echo no)"
printf '  argv (after the binary): '; printf '%q ' "${PROVIDER_ARGV[@]}"; printf '\n'
printf '  launch: launch-provider-cli.sh isolated, empty throwaway cwd, timeout %ss\n' "$SECS"
printf '  login files that may cross (names only): %s\n' "${PROVIDER_LOGIN_FILES[*]-none}"
printf '  login env vars that may cross (names only): %s\n' "${PROVIDER_LOGIN_ENV[*]-none}"
if [ "$SPEND" -ne 1 ]; then
  printf '  NOT RUN: no --spend, so no model call was made.\n'
  exit 0
fi
command -v "$CLI" >/dev/null 2>&1 || { printf '  NOT RUN: %s is not on PATH.\n' "$CLI"; exit 0; }

# shellcheck disable=SC1090
. "$LAUNCHER"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/lw-usage-probe-XXXXXX")" || die "mktemp -d failed"
trap 'launch_provider_cli_abort; launch_provider_cli_rmtree "$SCRATCH"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
CWD="$(mktemp -d "$SCRATCH/cwd-XXXXXX")" || die "mktemp -d failed"
OUT="$SCRATCH/out"; ERR="$SCRATCH/err"

if ! launch_provider_cli isolated "$SECS" "$CWD" "$OUT" "$ERR" "$CLI" "${PROVIDER_ARGV[@]}"; then
  printf '  launch not set up: %s (no process was started)\n' "${LPC_ERROR:-unknown}"
  exit 0
fi
printf '  exit: %s · timed out: %s · stdout bytes: %s · stderr bytes: %s\n' \
  "$LPC_RC" "$LPC_TIMED_OUT" "$(wc -c < "$OUT" | tr -d ' ')" "$(wc -c < "$ERR" | tr -d ' ')"
if [ -n "${PROBE_AUTH_NOT_LOGGED_IN_RE:-}" ] && grep -qE -- "$PROBE_AUTH_NOT_LOGGED_IN_RE" "$OUT" "$ERR" 2>/dev/null; then
  printf '  output matches the not-logged-in pattern: yes\n'
else
  printf '  output matches the not-logged-in pattern: no\n'
fi
if ! "$JQ" -se 'length == 1 and (.[0] | type) == "object"' "$OUT" >/dev/null 2>&1; then
  printf '  stdout is one JSON object: no\n'
  exit 0
fi
printf '  stdout is one JSON object: yes\n'
printf '  shape (every leaf; numbers only under a usage key; strings as their length):\n'
"$JQ" -r '
  def usagekey: test("token|usage|cache|cost|input|output|prompt|completion|reasoning|total"; "i");
  [paths(scalars) as $p
   | ($p | map(tostring) | join(".")) as $path
   | getpath($p) as $v
   | ($p | map(select(type == "string")) | any(usagekey)) as $u
   | "    \($path): " + (
       if ($v | type) == "string" then "<string len \($v | length)>"
       elif ($v | type) == "number" then (if $u then ($v | tostring) else "<number>" end)
       else ($v | tojson) end)]
  | .[]' "$OUT"
printf '  empty objects / arrays:\n'
"$JQ" -r '[paths(type == "object" or type == "array") as $p | select(getpath($p) | length == 0) | $p | map(tostring) | join(".")] | if length == 0 then "    (none)" else map("    " + .) | .[] end' "$OUT"
exit 0
