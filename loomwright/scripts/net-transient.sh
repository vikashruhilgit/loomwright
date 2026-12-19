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
# all. Callers: the claim adapter pr-claim.sh (gh_api retry), review-heal-next-step.sh (rh_read_retry, the `network`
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
