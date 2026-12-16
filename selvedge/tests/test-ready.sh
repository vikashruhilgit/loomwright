#!/usr/bin/env bash
# test-ready.sh — pins selvedge/lib/runner/ready.mjs: the `ready` poll `selvedge run` makes before
# anything launches, and the health-path probe `selvedge env init` offers a `ready` check from.
#
#   - every GET goes through the guard proxy: a listed remote that resolves to a private address is
#     refused by the proxy (403 remote_resolves_private), never polled direct;
#   - a proxy refusal is never "ready", even when ready.status is that refusal's own 403;
#   - https goes CONNECT + TLS over the tunnel and verifies the certificate: a local self-signed
#     server is reached with its CA passed programmatically, and is "no answer" without it — also
#     with NODE_TLS_REJECT_UNAUTHORIZED=0 in the environment (verification is set explicitly);
#   - polls start at least READY_POLL_INTERVAL_MS (5 s) apart (a fake clock, so the suite never
#     waits), the last status (or no answer) and the first 300 characters of the body, redacted whole before the cut, are
#     reported; a body over the 64 KiB read cap is never shown (BODY_NOT_SHOWN), and a no-answer
#     message is redacted whole before its first line is taken;
#   - probeHealthPaths tries /health, /healthz, /ready, /health/ready, /api/health in that order, one
#     GET each, and offers the first 2xx.
# Every arm turns red under its row of the brief's pin-mutation table.
#
# Hermetic: local fixture servers on 127.0.0.1, an injected lookup, a temp dir. Needs node (>= 18)
# and openssl (for the self-signed https arm); a missing one is a FAIL, never a skip.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$TESTS_DIR/.." && pwd)"
export SELVEDGE_LIB="$PLUGIN_DIR/lib"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
ko() { fail=$((fail + 1)); echo "  FAIL $1"; }

for tool in node openssl; do
  command -v "$tool" >/dev/null 2>&1 || { echo "  FAIL $tool is not on PATH (test-ready.sh needs it)"; echo "test-ready: 0 passed, 1 failed"; exit 1; }
done

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-ready.XXXXXX")" || exit 1
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME"

openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -days 2 \
  -subj /CN=localhost -addext subjectAltName=DNS:localhost >/dev/null 2>&1 \
  || ko "openssl could not make a self-signed localhost certificate"
export SELVEDGE_TEST_KEY="$TMP/key.pem" SELVEDGE_TEST_CERT="$TMP/cert.pem"

cat >"$TMP/driver.mjs" <<'JS'
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const lib = process.env.SELVEDGE_LIB;
const R = await import(pathToFileURL(`${lib}/runner/ready.mjs`).href);
const C = await import(pathToFileURL(`${lib}/comment-render.mjs`).href);

// serve(handler, { tls }) → { port, hits, close }: every request's method and path is recorded.
const serve = async (handler, { tls = false } = {}) => {
  const hits = [];
  const fn = (req, res) => { hits.push(`${req.method} ${req.url}`); req.resume(); handler(req, res); };
  const server = tls ? https.createServer({ key: readFileSync(process.env.SELVEDGE_TEST_KEY), cert: readFileSync(process.env.SELVEDGE_TEST_CERT) }, fn) : http.createServer(fn);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return { port: server.address().port, hits, close: () => new Promise((r) => { server.closeAllConnections?.(); server.close(() => r()); }) };
};
const cfg = (url, extra = {}, top = {}) => ({ origins: [new URL(url).origin], allow_remote: false, allow_remote_mutation: false, read_only: false, comment: { read_values: false, redact: [] }, ...top, ready: { url, status: 200, timeout_s: 60, ...extra } });
// A fake clock: now() moves only when sleep() is called; every sleep is recorded.
const fakeClock = () => { let t = 1e6; const sleeps = []; return { now: () => t, sleep: async (ms) => { sleeps.push(ms); t += ms; }, sleeps }; };
const out = {};

out.constants = { interval: R.READY_POLL_INTERVAL_MS, excerpt: R.READY_BODY_EXCERPT, paths: R.HEALTH_PATHS };

{ // a ready app: one poll, ready
  const s = await serve((q, r) => { r.writeHead(q.url === '/health/ready' ? 200 : 404); r.end('ok'); });
  const res = await R.pollReady({ config: cfg(`http://localhost:${s.port}/health/ready`) });
  out.ready_ok = { ...res, hits: s.hits };
  await s.close();
}
{ // never the status: polls 5 s apart (fake clock), last status and the redacted 300-char excerpt
  const body = `contact ops@example.com secret-abcdef ${'x'.repeat(300)}ZZZTAIL`;
  const s = await serve((q, r) => { r.writeHead(503); r.end(body); });
  const clock = fakeClock();
  const res = await R.pollReady({ config: cfg(`http://localhost:${s.port}/up`, { timeout_s: 12 }, { comment: { read_values: false, redact: ['secret-[a-z]+'] } }), now: clock.now, sleep: clock.sleep });
  out.not_ready = { ...res, sleeps: clock.sleeps, hits: s.hits.length, want: C.redactValue(body, ['secret-[a-z]+']).slice(0, 300), redacted: C.REDACTED };
  await s.close();
}
{ // a secret straddling the 300-char cut: redacted whole, never cut first (no fragment in clear)
  const pad = (n, secret) => `${' '.repeat(n)}${secret}${' '.repeat(60)}`;
  const bodies = {
    email: pad(295, 'abalice.secret@example.com'),
    token: pad(280, 'Tk9aQ7mZ3xV8bN2cL5wR1yU6pE4sD0fG7hJ2kM9qWx'),
    digits: pad(296, '12345678'),
    custom: pad(293, 'SECRET-abcdefgh'),
  };
  const s = await serve((q, r) => { r.writeHead(503); r.end(bodies[q.url.slice(1)] || ''); });
  out.straddle = { redacted: C.REDACTED };
  for (const k of Object.keys(bodies)) {
    const clock = fakeClock();
    const res = await R.pollReady({ config: cfg(`http://localhost:${s.port}/${k}`, { timeout_s: 1 }, { comment: { read_values: false, redact: ['SECRET-[a-z]{8}'] } }), now: clock.now, sleep: clock.sleep });
    out.straddle[k] = res.excerpt;
  }
  await s.close();
}
{ // a body over the 64 KiB read cap: never shown, so a secret the cap cut can never leak a part;
  // its status still counts, and a body that never ends settles at the cap (not at the time-out)
  const token = 'Zx9Qw8Er7Ty6Ui5Op4As3Df2Gh1Jk0LmNbVcXz';
  const over = `${'A'.repeat(65525)} ${token} tail`;
  const s = await serve((q, r) => {
    r.writeHead(503);
    if (q.url === '/endless') { r.write('B'.repeat(70000)); return; } // never ends
    r.end(over);
  });
  out.over_cap = { token, not_shown: R.BODY_NOT_SHOWN };
  for (const k of ['over', 'endless']) {
    const clock = fakeClock();
    const t0 = Date.now();
    const res = await R.pollReady({ config: cfg(`http://localhost:${s.port}/${k}`, { timeout_s: 1 }), now: clock.now, sleep: clock.sleep });
    out.over_cap[k] = { ...res, ms: Date.now() - t0 };
  }
  await s.close();
}
{ // a no-answer message is redacted whole BEFORE its first line is taken: a secret split across
  // lines (a comment.redact pattern that spans a newline) never leaves its first-line part in clear
  const clock = fakeClock();
  const url = 'ftp://h.test/SECRET-abc\ndefgh';
  const res = await R.pollReady({ config: { origins: ['http://localhost:1'], allow_remote: false, allow_remote_mutation: false, read_only: false, comment: { read_values: false, redact: ['SECRET-[a-z]+\\n[a-z]+'] }, ready: { url, status: 200, timeout_s: 1 } }, now: clock.now, sleep: clock.sleep });
  out.first_line = { ...res, redacted: C.REDACTED };
}
{ // a down app (a closed port): no answer
  const probe = net.createServer(); await new Promise((r) => probe.listen(0, '127.0.0.1', r));
  const port = probe.address().port; await new Promise((r) => probe.close(r));
  const clock = fakeClock();
  out.down = await R.pollReady({ config: cfg(`http://localhost:${port}/health`, { timeout_s: 1 }), now: clock.now, sleep: clock.sleep });
}
{ // through the guard proxy: a listed remote that resolves private is refused by the proxy, never polled
  const s = await serve((q, r) => { r.writeHead(200); r.end('up'); });
  let lookups = 0;
  const lookup = async () => { lookups += 1; return [{ address: '127.0.0.1', family: 4 }]; };
  const clock = fakeClock();
  const res = await R.pollReady({ config: cfg(`http://ready.selvedge.test:${s.port}/health`, { timeout_s: 1 }, { allow_remote: true }), lookup, now: clock.now, sleep: clock.sleep });
  out.private_remote = { ...res, lookups, hits: s.hits.length };
  // ready.status 403: the proxy's own 403 refusal must not count as the app answering 403
  const clock403 = fakeClock();
  const res403 = await R.pollReady({ config: cfg(`http://ready.selvedge.test:${s.port}/health`, { status: 403, timeout_s: 1 }, { allow_remote: true }), lookup, now: clock403.now, sleep: clock403.sleep });
  out.private_remote_403 = { ...res403, hits: s.hits.length };
  await s.close();
}
{ // https: CONNECT + TLS through the proxy to a local self-signed server, CA passed programmatically
  const s = await serve((q, r) => { r.writeHead(200); r.end('secure up'); }, { tls: true });
  const config = cfg(`https://localhost:${s.port}/health`, { timeout_s: 1 });
  out.https_ca = { ...(await R.pollReady({ config, ca: readFileSync(process.env.SELVEDGE_TEST_CERT) })), hits: [...s.hits] };
  const clock = fakeClock();
  out.https_no_ca = { ...(await R.pollReady({ config, now: clock.now, sleep: clock.sleep })), hits: s.hits.length - out.https_ca.hits.length };
  await s.close();
}
{ // the probe: in order, one GET each, the first 2xx
  const both = await serve((q, r) => { r.writeHead(['/health', '/healthz'].includes(q.url) ? 200 : 404); r.end(''); });
  out.probe_first = { found: await R.probeHealthPaths({ origin: `http://localhost:${both.port}` }), hits: both.hits };
  await both.close();
  const last = await serve((q, r) => { r.writeHead(q.url === '/api/health' ? 204 : 404); r.end(''); });
  out.probe_last = { found: await R.probeHealthPaths({ origin: `http://localhost:${last.port}` }), hits: last.hits };
  await last.close();
  const none = await serve((q, r) => { r.writeHead(503); r.end(''); });
  out.probe_none = { found: await R.probeHealthPaths({ origin: `http://localhost:${none.port}` }), hits: none.hits.length };
  await none.close();
}
process.stdout.write(`${JSON.stringify(out)}\n`);
JS

node "$TMP/driver.mjs" >"$TMP/out.json" 2>"$TMP/err.txt" \
  || ko "ready driver ran: $(tail -n 5 "$TMP/err.txt")"

# The no-CA https poll again, with NODE_TLS_REJECT_UNAUTHORIZED=0 inherited by the process: an
# option left to Node's default would turn verification off here.
cat >"$TMP/insecure-env.mjs" <<'JS'
import https from 'node:https';
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const R = await import(pathToFileURL(`${process.env.SELVEDGE_LIB}/runner/ready.mjs`).href);
let hits = 0;
const server = https.createServer({ key: readFileSync(process.env.SELVEDGE_TEST_KEY), cert: readFileSync(process.env.SELVEDGE_TEST_CERT) }, (q, r) => { hits += 1; r.writeHead(200); r.end('secure up'); });
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `https://localhost:${server.address().port}/health`;
let t = 1e6;
const res = await R.pollReady({ config: { origins: [new URL(url).origin], allow_remote: false, allow_remote_mutation: false, read_only: false, comment: { read_values: false, redact: [] }, ready: { url, status: 200, timeout_s: 1 } }, now: () => t, sleep: async (ms) => { t += ms; } });
server.closeAllConnections?.();
await new Promise((r) => server.close(() => r()));
process.stdout.write(`${JSON.stringify({ ...res, hits, env: process.env.NODE_TLS_REJECT_UNAUTHORIZED })}\n`);
JS
if NODE_TLS_REJECT_UNAUTHORIZED=0 node "$TMP/insecure-env.mjs" >"$TMP/insecure.json" 2>"$TMP/insecure-err.txt"; then
  node -e 'const fs = require("fs"); const o = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); o.https_no_ca_insecure_env = JSON.parse(fs.readFileSync(process.argv[2], "utf8")); fs.writeFileSync(process.argv[1], JSON.stringify(o));' "$TMP/out.json" "$TMP/insecure.json" \
    || ko "could not merge the NODE_TLS_REJECT_UNAUTHORIZED=0 result"
else
  ko "NODE_TLS_REJECT_UNAUTHORIZED=0 driver ran: $(tail -n 5 "$TMP/insecure-err.txt")"
fi

# check <label> <js expression over R> [<dump expression>]
check() {
  local got
  got="$(node -e '
const R = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
let v; try { v = eval(process.argv[2]); } catch (e) { v = "error: " + e.message; }
if (v === true) process.stdout.write("true");
else { let d = ""; try { d = process.argv[3] ? JSON.stringify(eval(process.argv[3])) : ""; } catch (e) { d = e.message; } process.stdout.write("false " + d.slice(0, 1200)); }' "$TMP/out.json" "$2" "${3:-}" 2>&1)"
  if [ "$got" = "true" ]; then ok "$1"; else ko "$1 — $got"; fi
}

echo "-- the constants"
check "poll interval floor: READY_POLL_INTERVAL_MS is 5000 (at most one poll every 5 s)" 'R.constants.interval === 5000' 'R.constants'
check "body excerpt capped at 300 chars (READY_BODY_EXCERPT)" 'R.constants.excerpt === 300' 'R.constants'

echo "-- pollReady"
check "a ready app (fixture answering 200): ready after one GET of the URL, through the proxy" \
  'const r = R.ready_ok; r.ready === true && r.status === 200 && r.attempts === 1 && r.hits.join() === "GET /health/ready"' 'R.ready_ok'
check "never the status within timeout_s 12: polls at 0, 5 and 10 s (each sleep tops up to 5 s), not ready, last status 503" \
  'const r = R.not_ready; r.ready === false && r.status === 503 && r.attempts === 3 && r.hits === 3 && r.sleeps.length === 2 && r.sleeps.every((ms) => ms >= 5000)' 'R.not_ready'
check "the excerpt is redacted (an email in the body prints [redacted]; comment.redact applies too) and capped at 300 chars" \
  'const r = R.not_ready; r.excerpt === r.want && r.excerpt.includes(r.redacted) && !r.excerpt.includes("ops@example.com") && !r.excerpt.includes("secret-abcdef") && !r.excerpt.includes("ZZZTAIL")' 'R.not_ready'
check "a secret straddling char 300 (an email, a 42-char token, a digit run, a comment.redact match) is redacted whole: no fragment in clear" \
  'const s = R.straddle; ["email", "token", "digits", "custom"].every((k) => s[k].replace(/ /g, "") === s.redacted) && !/abalice|Tk9a|1234|SECRET-/.test(JSON.stringify(s))' 'R.straddle'
check "a cut inside a [redacted] marker keeps the whole marker (never a half marker that reads as data)" \
  'const e = R.straddle.email; e.endsWith(R.straddle.redacted) && e.length === 295 + R.straddle.redacted.length' 'R.straddle'
check "a 503 body over the 64 KiB cap with a 38-char token straddling the cut: no excerpt at all (BODY_NOT_SHOWN), no 6-char prefix of the token, status 503 still reported" \
  'const o = R.over_cap; const r = o.over; r.ready === false && r.status === 503 && r.excerpt === o.not_shown && !r.excerpt.includes(o.token.slice(0, 6)) && !/Zx9Q|AAAA/.test(JSON.stringify(o.over))' 'R.over_cap'
check "a body that never ends settles at the 64 KiB cap with its status (503, not the time-out'\''s no answer), no excerpt" \
  'const o = R.over_cap; const r = o.endless; r.ready === false && r.status === 503 && r.excerpt === o.not_shown && r.ms < 900' 'R.over_cap'
check "a no-answer message is redacted whole before its first line is taken: a secret spanning a newline prints [redacted], no part of it in clear" \
  'const r = R.first_line; r.status === null && r.excerpt.includes(r.redacted) && !/SECRET|abc|defgh/.test(r.excerpt) && !r.excerpt.includes("\n")' 'R.first_line'
check "a down app: not ready, status null (no answer), one poll within timeout_s 1" \
  'const r = R.down; r.ready === false && r.status === null && r.attempts === 1 && r.excerpt.length > 0' 'R.down'
check "through the guard proxy: a listed remote resolving to 127.0.0.1 is refused 403 remote_resolves_private; the app is never polled" \
  'const r = R.private_remote; r.ready === false && r.status === 403 && r.excerpt.includes("remote_resolves_private") && r.lookups === 1 && r.hits === 0' 'R.private_remote'
check "a proxy refusal is never ready: ready.status 403 and the proxy's own 403 remote_resolves_private ⇒ not ready, last status 403, the BLOCKED reason in the excerpt" \
  'const r = R.private_remote_403; r.ready === false && r.status === 403 && /BLOCKED remote_resolves_private/.test(r.excerpt) && r.hits === 0' 'R.private_remote_403'
check "https poll through CONNECT + TLS reaches a local self-signed server (CA passed programmatically)" \
  'const r = R.https_ca; r.ready === true && r.status === 200 && r.hits.join() === "GET /health"' 'R.https_ca'
check "https without that CA: certificate verification stays on — no answer, the TLS error in the excerpt, nothing served" \
  'const r = R.https_no_ca; r.ready === false && r.status === null && /certificate/i.test(r.excerpt) && r.hits === 0' 'R.https_no_ca'
check "https without that CA under an inherited NODE_TLS_REJECT_UNAUTHORIZED=0: verification still on — no answer, nothing served" \
  'const r = R.https_no_ca_insecure_env; r.env === "0" && r.ready === false && r.status === null && /certificate/i.test(r.excerpt) && r.hits === 0' 'R.https_no_ca_insecure_env'

echo "-- probeHealthPaths"
check "probeHealthPaths tries /health first and offers the first 2xx" \
  'const p = R.probe_first; p.found && p.found.url.endsWith("/health") && p.found.status === 200 && p.hits.join() === "GET /health"' 'R.probe_first'
check "it tries /health, /healthz, /ready, /health/ready, /api/health in that order, one GET each; a 204 counts as 2xx" \
  'const p = R.probe_last; p.found && p.found.url.endsWith("/api/health") && p.found.status === 204 && p.hits.join() === "GET /health,GET /healthz,GET /ready,GET /health/ready,GET /api/health"' 'R.probe_last'
check "none answering 2xx: null after exactly five GETs" 'R.probe_none.found === null && R.probe_none.hits === 5' 'R.probe_none'

echo "-- static"
READY="$PLUGIN_DIR/lib/runner/ready.mjs"
n="$(grep -c 'process\.env' "$READY")"
[ "$n" = "0" ] && ok "ready.mjs reads no environment variable (lookup, ca, now and sleep are programmatic)" || ko "ready.mjs reads process.env ($n hits)"
grep -qF "from '../env-config.mjs'" "$READY" && ! grep -qE 'new URL\([^)]*\)\.(port|hostname)' "$READY" \
  && ok "ready.mjs takes protocol, host and port from env-config.mjs's parseOrigin" || ko "ready.mjs parses an origin itself"
grep -qE "^import .*startProxy.* from './proxy.mjs'" "$READY" && ! grep -qE "from 'node:https'" "$READY" \
  && ok "ready.mjs polls through the guard proxy (startProxy), never node:https direct" || ko "ready.mjs does not go through startProxy"

echo "test-ready: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
