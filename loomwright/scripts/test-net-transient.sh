#!/usr/bin/env bash
# test-net-transient.sh — net-transient.sh's one answer (automate-followups/41): which error lines are a temporary
# network / GitHub-side failure (retried, parked as `network`) and which are refusals or answers (never retried).
# Also pins that no other script keeps its own copy of the pattern.
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=net-transient.sh disable=SC1091
. "$HERE/net-transient.sh"
pass=0; fail=0
ok() { echo "  ok: $1"; pass=$((pass+1)); }
no() { echo "  FAIL: $1"; fail=$((fail+1)); }

echo "== transient =="
while IFS= read -r l; do
  [ -n "$l" ] || continue
  if net_transient "$l"; then ok "transient: $l"; else no "should be transient: $l"; fi
done <<'EOF'
error connecting to api.github.com
unreadable reason=error connecting to api.github.com; nothing more is pushed
claim_lost — pr-claim.sh renew-if-due exit 12: unreadable reason=error connecting to api.github.com; nothing more is pushed
check your internet connection or https://githubstatus.com
Post "https://api.github.com/graphql": dial tcp: lookup api.github.com: no such host
Get "https://api.github.com/repos/o/r": read tcp 10.0.0.2:5555->140.82.112.6:443: read: connection reset by peer
dial tcp 140.82.112.6:443: connect: connection refused
net/http: TLS handshake timeout
dial tcp 140.82.112.6:443: i/o timeout
Could not resolve host: github.com
gh: HTTP 502: Bad Gateway
gh: HTTP 503: Service Unavailable (https://api.github.com/graphql)
HTTP 504
502 Bad Gateway
unexpected EOF
context deadline exceeded (Client.Timeout exceeded while awaiting headers)
connect: network is unreachable
pr_unreadable — gh pr view could not read the PR head (last error: error connecting to api.github.com)
EOF

echo "== not transient =="
while IFS= read -r l; do
  if net_transient "$l"; then no "should NOT be transient: '$l'"; else ok "not transient: '$l'"; fi
done <<'EOF'

gh: HTTP 404: Not Found
gh: HTTP 401: Bad credentials
HTTP 403: Resource not accessible by integration
HTTP 422: Validation Failed
held holder=loomwright@rival/run-9 kind=loomwright lease_until=2026-12-19T10:00:00Z
expired holder=loomwright@test-host/run-1
not_held holder=loomwright@test-host/run-1
unparseable comments JSON: jq: error (at <stdin>:1): Cannot index string with "id"
the created claim comment has no numeric id
fix_floor_invalid — fix-floor.sh refused the value
jq is not installed
retake refused: held holder=loomwright@rival/run-9
port 5020 is open
EOF

echo "== one copy of the pattern =="
hits="$(grep -lE '^[^#]*error connecting to' "$HERE"/*.sh "$HERE"/adapters/*/*.sh "$HERE"/automate-helpers.d/*.sh "$HERE"/automate-lanes.d/*.sh 2>/dev/null \
  | grep -v -E '/test-[^/]*$|/net-transient\.sh$' || true)"
if [ -z "$hits" ]; then ok "no script outside net-transient.sh names the pattern"; else no "a copy of the pattern: $hits"; fi
# every claim adapter (adapters/<name>/pr-claim.sh — named by glob, never by adapter) and both drivers source the lib
set -- "$HERE"/adapters/*/pr-claim.sh
[ -f "$1" ] || no "no claim adapter found under adapters/*/pr-claim.sh"
for f in "$@" "$HERE/review-heal-next-step.sh" "$HERE/automate-next-step.sh"; do
  [ -f "$f" ] || continue; r="${f#"$HERE"/}"
  if grep -q 'net-transient.sh' "$f"; then ok "$r sources net-transient.sh"; else no "$r does not source net-transient.sh"; fi
done

echo "== net_drain_transient: another holder is never network =="
. "$HERE/net-transient.sh"
for l in "claim_lost — pr-claim.sh renew-if-due exit 10: held holder=b@x kind=other reason=error connecting to x; nothing more is pushed" \
         "push_failed: held holder=b@x reason=connection reset"; do
  if net_drain_transient "$l"; then no "net_drain_transient took a held-by-another line: $l"; else ok "held-by-another is not network: ${l:0:60}"; fi
done
l="claim_lost — pr-claim.sh renew-if-due exit 12: unreadable reason=error connecting to api.github.com; nothing more is pushed"
if net_drain_transient "$l"; then ok "the L6 exit-12 detail is network"; else no "the L6 exit-12 detail read as not network"; fi
for f in review-heal-next-step.sh automate-next-step.sh; do
  if grep -q 'net_drain_transient "\$d"' "$HERE/$f"; then ok "$f classifies a drain detail with net_drain_transient"; else no "$f does not use net_drain_transient"; fi
done

echo "== the network retry line: one shape, one counter =="
RT="$(mktemp -d)"; trap 'rm -rf "$RT"' EXIT
P1=https://github.com/o/r/pull/12; P2=https://github.com/o/r/pull/120
{ printf '# Automate Run: x\n## Current\n- item: a.md | status: escalated | pr: %s\n## Progress\n' "$P1"
  printf -- '- 2026-12-19T10:00:00Z %s parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again\n' "$(net_retry_text 1 "$P1")"
  printf -- '- 2026-12-19T10:05:00Z %s parked escalated network (gh pr view) — GitHub answers again\n' "$(net_retry_text 1 "$P2")"
  printf -- '- 2026-12-19T10:09:00Z %s parked escalated network (pr-claim.sh renew-if-due) — GitHub answers again\n' "$(net_retry_text 2 "$P1")"
  printf '## Queue\n- network retry 9: %s parked (outside Progress: never counted)\n' "$P1"; } > "$RT/rf.md"
[ "$(net_retry_count "$RT/rf.md" "$P1")" = 2 ] && ok "net_retry_count reads back what net_retry_text writes (2 for #12; #120 and other sections not counted)" \
  || no "net_retry_count read $(net_retry_count "$RT/rf.md" "$P1") for #12, expected 2"
[ "$(net_retry_count "$RT/rf.md" "$P2")" = 1 ] && ok "net_retry_count counts a longer PR number apart from its prefix" || no "net_retry_count for #120 is not 1"
if net_retry_newest "$RT/rf.md" "$P1"; then ok "net_retry_newest: the newest Progress line is #12's retry"; else no "net_retry_newest missed #12's newest retry line"; fi
if net_retry_newest "$RT/rf.md" "$P2"; then no "net_retry_newest took #120 though #12's line is newer"; else ok "net_retry_newest: an older retry line is not the newest"; fi
hits="$(grep -nE '^[^#]*network retry \[0-9\]' "$HERE"/*.sh "$HERE"/adapters/*/*.sh "$HERE"/automate-helpers.d/*.sh "$HERE"/automate-lanes.d/*.sh 2>/dev/null \
  | grep -v -E '^[^:]*/test-[^/:]*:|^[^:]*/net-transient\.sh:' || true)"
if [ -z "$hits" ]; then ok "no script outside net-transient.sh matches the network retry line itself"; else no "a copy of the retry-line reader: $hits"; fi
if grep -q 'net_retry_text "' "$HERE/automate-next-step.sh" && ! grep -qE '^[^#]*\) network retry \$\(\(' "$HERE/automate-next-step.sh"; then
  ok "automate-next-step.sh writes the retry line through net_retry_text"; else no "automate-next-step.sh writes its own retry line text"; fi
for f in automate-auto-resume.sh automate-next-step.sh automate-lanes.d/handmerge.sh; do
  if grep -q 'net_retry_count ' "$HERE/$f"; then ok "$f counts retries with net_retry_count"; else no "$f does not use net_retry_count"; fi
done

echo "== net_gh_method: what gh api will send =="
for c in "GET|repos/o/r/issues/1/comments" "GET|--paginate repos/o/r/issues/1/comments" "POST|-X POST repos/o/r/issues/1/comments -f body=x" \
         "PATCH|-X PATCH repos/o/r/issues/comments/9 -f body=x" "DELETE|-X DELETE repos/o/r/issues/comments/9" \
         "POST|repos/o/r/issues/1/comments -f body=x" "POST|repos/o/r/issues/1/comments -F body=@f" "POST|repos/o/r/x --input f.json" \
         "POST|repos/o/r/x --raw-field body=x" "POST|repos/o/r/x --field=body=x" "PATCH|--method PATCH repos/o/r/x -f a=b" \
         "PATCH|--method=patch repos/o/r/x" "DELETE|-XDELETE repos/o/r/x"; do
  want="${c%%|*}"; set -f; set -- ${c#*|}; set +f
  got="$(net_gh_method "$@")"
  if [ "$got" = "$want" ]; then ok "net_gh_method ${c#*|} ⇒ $want"; else no "net_gh_method ${c#*|} ⇒ $got, expected $want"; fi
done
if grep -q 'm="$(net_gh_method "$@")"' "$HERE/adapters/"*/pr-claim.sh; then ok "the claim adapter decides retry with net_gh_method"; else no "the claim adapter guesses the method itself"; fi

echo "== NET_PR_UNREAD: one copy of the hold text the watcher matches =="
hits="$(grep -nF 'GitHub may still be unreachable' "$HERE"/*.sh "$HERE"/adapters/*/*.sh "$HERE"/automate-helpers.d/*.sh "$HERE"/automate-lanes.d/*.sh 2>/dev/null \
  | grep -v -E '^[^:]*/test-[^/:]*:|^[^:]*/net-transient\.sh:' || true)"
if [ -z "$hits" ]; then ok "no script outside net-transient.sh restates the hold text"; else no "a copy of the hold text: $hits"; fi
if grep -q '"\$NET_PR_UNREAD"' "$HERE/automate-auto-resume.sh" && grep -q '\*"\$NET_PR_UNREAD"\*' "$HERE/automate-merge-watch.sh"; then
  ok "network_back prints NET_PR_UNREAD and the merge watcher matches NET_PR_UNREAD"; else no "the writer or the matcher does not use NET_PR_UNREAD"; fi

echo
echo "test-net-transient: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
