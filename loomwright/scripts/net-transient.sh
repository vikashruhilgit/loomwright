#!/usr/bin/env bash
# net-transient.sh — the ONE answer to "is this error line a temporary network or GitHub-side failure?"
# (automate-followups/41, run automate-2026-12-17-202218 lane L6: one `error connecting to api.github.com` during a
# claim renew ended a healthy drain for good). SOURCED, never run: it defines one function and sets nothing else.
#
#   net_transient <text>   0 when <text> (any number of lines) names a transient failure, else 1
#
# Transient = a connection-level error (the request never reached GitHub, or its answer never came back) or a
# GitHub server error (HTTP 5xx). Everything else is NOT transient: a 4xx (401/403/404/422 — the request reached
# GitHub and was refused), an auth or permission error, a parse error, an empty line. A caller that retries on this
# answer therefore never retries a refusal, and a claim answer (held / expired / not_held) is not an error line at
# all. Callers: the core PR claim pr-claim.sh (gh_api retry), review-heal-next-step.sh (rh_read_retry, the `network`
# escalation cause), automate-next-step.sh (an older `other` park's drain detail). No caller keeps its own copy of
# the pattern (test-net-transient.sh pins that).
# bash 3.2 / BSD-userland safe: one grep -E -i, no GNU flags.
NET_TRANSIENT_ERE='error connecting to|connection (refused|reset|timed out|closed)|could not resolve host|no such host|temporary failure in name resolution|network is (unreachable|down)|i/o timeout|tls handshake timeout|unexpected eof|context deadline exceeded|operation timed out|check your internet connection|http 5[0-9][0-9]|(^|[^0-9])50[234] (bad gateway|service unavailable|gateway time-?out)|server error|something went wrong while executing your query'
net_transient() {
  [ -n "${1:-}" ] || return 1
  grep -E -i -q "$NET_TRANSIENT_ERE" <<<"$1"
}
# net_drain_transient <drain esc_detail> — net_transient for a drain's ESCALATED detail, except that a claim held by
# ANOTHER holder (pr-claim.sh exit 10, or its `held holder=` answer) is never network, whatever words its line carries:
# exit 10 stays an immediate stop (automate-followups/41).
net_drain_transient() {
  case "${1:-}" in *'exit 10'*|*'held holder='*) return 1 ;; esac
  net_transient "${1:-}"
}
# The `network retry <k>: <pr> …` Progress line — RECONCILE writes one per network re-drain (automate-next-step.sh
# ns_settle), and the automatic bound (automate-auto-resume.sh network_back) and lane-status's `network_retry` count
# them. Its shape lives HERE only, so the writer and every reader move together (test-net-transient.sh pins it).
# net_retry_text <k> <pr> — the line's text after its timestamp, up to the PR
net_retry_text() { printf 'network retry %s: %s' "$1" "$2"; }
# net_retry_count <runfile> <pr> — how many such lines name <pr> in the run file's `## Progress`
net_retry_count() {
  NET_P="$2 " awk 'BEGIN { p = ENVIRON["NET_P"] } /^## / { s = ($0 == "## Progress"); next }
    s && / network retry [0-9]+: / && index($0, p) { n++ } END { print n + 0 }' "$1" 2>/dev/null || echo 0
}
# net_retry_newest <runfile> <pr> — 0 when the newest dated `## Progress` line is such a line naming <pr>
net_retry_newest() {
  local t
  t="$(awk '/^## / { sec = $0; next } sec == "## Progress" && /^- [0-9][0-9][0-9][0-9]-/ { t = $0 } END { print t }' "$1" 2>/dev/null)"
  case "$t" in *" network retry "[0-9]*": $2 "*) return 0 ;; *) return 1 ;; esac
}
# net_gh_method <gh api args…> — the HTTP method `gh api` will send, so a caller retries only an idempotent call:
# an explicit `-X`/`--method` wins; without one, `gh api` sends POST whenever a field or a body is given (`-f`,
# `-F`, `--field`, `--raw-field`, `--input`), else GET. Never guess GET for a call gh would POST.
net_gh_method() {
  local a prev="" m="" body=0
  for a in "$@"; do
    case "$prev" in -X|--method) m="$a" ;; esac
    case "$a" in
      -X?*) m="${a#-X}" ;;
      --method=*) m="${a#--method=}" ;;
      -f|-F|--field|--raw-field|--input|-f?*|-F?*|--field=*|--raw-field=*|--input=*) body=1 ;;
    esac
    prev="$a"
  done
  if [ -n "$m" ]; then printf '%s' "$m" | tr '[:lower:]' '[:upper:]'
  elif [ "$body" = 1 ]; then printf POST
  else printf GET; fi
}
# The hold text automate-auto-resume.sh's network_back prints when its own PR read did not answer OPEN. The merge
# watcher matches it to leave its once-per-park latch off (the next poll that reads the PR retries), so the two
# share this ONE copy (test-net-transient.sh pins it).
NET_PR_UNREAD='does not read OPEN (GitHub may still be unreachable)'
