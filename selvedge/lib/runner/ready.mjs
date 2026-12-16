// runner/ready.mjs — selvedge.json `ready`: poll a health URL until the app answers, and the
// health-path probe `selvedge env init` offers a `ready` check from.
//
// Every GET goes through the runner-owned guard proxy (proxy.mjs startProxy), never straight to the
// app, so the proxy's allowlist and remote_resolves_private checks apply to a poll exactly as to the
// browser's traffic:
//   http   an absolute-form request to the proxy (`GET http://host:port/path`)
//   https  `CONNECT host:port` to the proxy, then TLS over the tunnel (certificate verification is
//          never turned off: `rejectUnauthorized: true` is set explicitly, so an inherited
//          NODE_TLS_REJECT_UNAUTHORIZED=0 cannot disable it; a test passes its own `ca`
//          programmatically) and the GET inside it
// Protocol, host and port come from env-config.mjs's parseOrigin (the one origin parser).
//
// A poll that nothing answers — the proxy could not reach the app (its own 502, PROXY_ERROR_HEADER),
// the CONNECT was not established, a TLS error, a time-out — is "no answer", with the error's
// message (whole: its first line is taken only AFTER redaction, in excerptOf) as the body. A body
// over BODY_CAP, or one whose read failed part-way, is never shown at all: its body is
// BODY_NOT_SHOWN, since a secret cut by the cap no longer matches its whole-value redaction pattern
// (the convention every 64 KiB-cut reply follows: a cut body has no value); its status still counts.
// A refusal the proxy wrote itself (X-Selvedge-Blocked) is never "ready", whatever its status: the
// app was not reached. Polls start at most once every READY_POLL_INTERVAL_MS.
//
// Node >= 18, standard library only. Reads no environment variable: `lookup`, `ca`, `now` and
// `sleep` are programmatic options only (tests inject them).
import http from 'node:http';
import net from 'node:net';
import tls from 'node:tls';
import { parseOrigin } from '../env-config.mjs';
import { REDACTED, redactValue } from '../comment-render.mjs';
import { BLOCKED_HEADER, PROXY_ERROR_HEADER, startProxy } from './proxy.mjs';

// The floor between two poll starts (the app's health URL may be rate-limited).
export const READY_POLL_INTERVAL_MS = 5000;
// The most characters of the last body a not-ready line shows (after redaction is applied to them).
export const READY_BODY_EXCERPT = 300;
// The longest one GET may take (also bounded by the time left).
export const READY_REQUEST_TIMEOUT_MS = 5000;
// The paths `env init` tries, in this order, on the chosen origin.
export const HEALTH_PATHS = Object.freeze(['/health', '/healthz', '/ready', '/health/ready', '/api/health']);
// The longest one probe GET may take.
export const PROBE_TIMEOUT_MS = 2000;

// The most body bytes one GET reads (more than the excerpt needs); a longer body is not shown.
const BODY_CAP = 64 * 1024;
// The body a poll reports for a reply it did not read whole (over BODY_CAP, or a read that failed).
export const BODY_NOT_SHOWN = '(body over 64 KiB or not read whole, not shown)';

const defaultSleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The whole message of an error (never cut here: excerptOf takes its first line after redaction).
const messageOf = (e) => String((e && e.message) || e || 'no answer');

// readBody(res) → Promise<{ text, cut }>: the whole body as text, or { text: null, cut: true } when
// it ran past BODY_CAP (it settles at the cap; the caller's done() then destroys the sockets, so
// nothing past the cap is waited for) or its read failed part-way. A part of a body is never
// returned, so it can never reach a redactor cut.
function readBody(res) {
  return new Promise((resolve) => {
    const chunks = [];
    let size = 0;
    let settled = false;
    const finish = (r) => {
      if (settled) return;
      settled = true;
      resolve(r);
    };
    res.on('data', (c) => {
      if (settled) return;
      size += c.length;
      if (size > BODY_CAP) {
        chunks.length = 0;
        finish({ text: null, cut: true });
        return;
      }
      chunks.push(c);
    });
    res.on('end', () => finish({ text: Buffer.concat(chunks).toString('utf8'), cut: false }));
    res.on('error', () => finish({ text: null, cut: true }));
    res.on('aborted', () => finish({ text: null, cut: true }));
  });
}

// The TLS name checks for an https target: SNI only for a DNS name (RFC 6066 forbids an IP there);
// the certificate is checked against `host` (the bare name or address) either way.
function tlsOptions(target) {
  const bare = target.hostname.replace(/^\[(.*)\]$/, '$1');
  return { bare, servername: net.isIP(bare) ? undefined : target.hostname };
}

// One GET of `url` through the proxy at `proxyPort` → Promise<{ status: number | null, body, blocked }>.
// status null is "no answer" (body: why, the error's whole message). body is the whole reply, or
// BODY_NOT_SHOWN for one not read whole (header). Never rejects.
export function getThroughProxy(url, { proxyPort, ca, timeoutMs = READY_REQUEST_TIMEOUT_MS } = {}) {
  return new Promise((resolve) => {
    let parsed;
    let target;
    try {
      parsed = new URL(url);
      target = parseOrigin(parsed.origin);
    } catch {
      target = null;
    }
    if (!target) {
      resolve({ status: null, body: `not an http(s) URL: ${url}`, blocked: null });
      return;
    }
    let settled = false;
    const sockets = [];
    const done = (result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      for (const s of sockets) s.destroy();
      resolve(result);
    };
    const noAnswer = (e) => done({ status: null, body: messageOf(e), blocked: null });
    const timer = setTimeout(() => noAnswer(new Error(`no answer within ${timeoutMs} ms`)), Math.max(1, timeoutMs));
    const hostHeader = `${target.hostname}${parsed.port ? `:${parsed.port}` : ''}`;
    const onResponse = (res) => {
      readBody(res).then(({ text, cut }) => {
        if (res.headers[PROXY_ERROR_HEADER] !== undefined) noAnswer(new Error(cut ? `the proxy could not reach the app ${BODY_NOT_SHOWN}` : (text.trim() || 'the proxy could not reach the app')));
        else done({ status: res.statusCode, body: cut ? BODY_NOT_SHOWN : text, blocked: res.headers[BLOCKED_HEADER] || null });
      });
    };

    if (target.protocol === 'http:') {
      const req = http.request({ host: '127.0.0.1', port: proxyPort, method: 'GET', path: parsed.href, headers: { host: hostHeader, connection: 'close' } });
      req.on('socket', (s) => sockets.push(s));
      req.on('response', onResponse);
      req.on('error', noAnswer);
      req.end();
      return;
    }

    // https: CONNECT host:port, then TLS over the tunnel, then the GET inside it
    const connect = http.request({ host: '127.0.0.1', port: proxyPort, method: 'CONNECT', path: `${target.hostname}:${target.port}` });
    connect.on('socket', (s) => sockets.push(s));
    connect.on('error', noAnswer);
    connect.on('connect', (res, socket) => {
      sockets.push(socket);
      if (res.statusCode !== 200) {
        const blocked = res.headers[BLOCKED_HEADER];
        if (blocked) done({ status: res.statusCode, body: `BLOCKED ${blocked}`, blocked });
        else noAnswer(new Error(`the proxy did not open a tunnel (${res.statusCode})`));
        return;
      }
      const { bare, servername } = tlsOptions(target);
      const secure = tls.connect({ socket, servername, host: bare, ca, rejectUnauthorized: true });
      sockets.push(secure);
      secure.on('error', noAnswer);
      const req = http.request({ method: 'GET', path: `${parsed.pathname}${parsed.search}`, headers: { host: hostHeader, connection: 'close' }, createConnection: () => secure });
      req.on('response', onResponse);
      req.on('error', noAnswer);
      req.end();
    });
    connect.end();
  });
}

// pollReady({ config, lookup?, ca?, now?, sleep?, redact? }) → Promise<{ ready, status, excerpt,
// attempts }>. Polls config.ready.url (GET, through a guard proxy started for the poll and closed
// after) until it answers config.ready.status, for at most config.ready.timeout_s; polls start at
// least READY_POLL_INTERVAL_MS apart. `status` is the last poll's status (null: no answer);
// `excerpt` the first READY_BODY_EXCERPT characters of its body, redacted with redactValue and
// `redact` (the config's comment.redact by default) — the same redaction read values get.
export async function pollReady({ config, lookup, ca, now = Date.now, sleep = defaultSleep, redact } = {}) {
  if (!config || !config.ready) throw new TypeError('pollReady needs a loaded config with a "ready" block');
  const { url, status: want, timeout_s: timeoutS } = config.ready;
  const patterns = redact !== undefined ? redact : (config.comment && config.comment.redact) || [];
  const proxyOptions = { config };
  if (lookup !== undefined) proxyOptions.lookup = lookup;
  const proxy = await startProxy(proxyOptions);
  const deadline = now() + timeoutS * 1000;
  let attempts = 0;
  let last = { status: null, body: 'no answer' };
  // a no-answer body is an error message: its first line only, taken after redaction
  const excerpt = (r) => excerptOf(r.body, patterns, { firstLine: r.status === null });
  const outcome = (ready, r) => ({ ready, status: r.status, excerpt: excerpt(r), attempts });
  try {
    for (;;) {
      const t0 = now();
      attempts += 1;
      const r = await getThroughProxy(url, { proxyPort: proxy.port, ca, timeoutMs: Math.min(READY_REQUEST_TIMEOUT_MS, Math.max(1, deadline - t0)) });
      const { status } = r;
      // a guard refusal (r.blocked) is the proxy's own reply, not the app's, so it never counts
      if (!r.blocked) {
        if (status === want) return { ready: true, status, excerpt: excerpt(r), attempts };
      }
      last = r;
      const next = t0 + READY_POLL_INTERVAL_MS;
      if (next >= deadline) break;
      const wait = next - now();
      if (wait > 0) await sleep(wait);
    }
    return outcome(false, last);
  } finally {
    await proxy.close();
  }
}

// The redacted body excerpt a not-ready line shows. `text` is always a whole value (a body read
// whole, BODY_NOT_SHOWN, or an error's whole message — never a part of one), and it is redacted
// BEFORE any cut: cutting first (to 300 characters, or to the first line with `firstLine`) would
// split a secret straddling the cut so its whole-value pattern no longer matches and its first part
// prints in clear. A cut that lands inside a `[redacted]` marker keeps the whole marker (the excerpt
// may run up to REDACTED.length - 1 past READY_BODY_EXCERPT), so a half marker never reads as data.
function excerptOf(text, redact, { firstLine = false } = {}) {
  const body = String(text === null || text === undefined ? '' : text);
  const red = redactValue(body, redact);
  const shown = firstLine ? red.split('\n')[0] : red;
  let cut = READY_BODY_EXCERPT;
  const at = shown.indexOf(REDACTED, Math.max(0, cut - REDACTED.length + 1));
  if (at !== -1 && at < cut && at + REDACTED.length > cut) cut = at + REDACTED.length;
  return shown.slice(0, cut);
}

// probeHealthPaths({ origin, lookup?, ca? }) → Promise<{ url, status } | null>: one GET each of
// HEALTH_PATHS on `origin`, in order, through a guard proxy that lists only that origin; the first
// that answers 2xx, or null when none does.
export async function probeHealthPaths({ origin, lookup, ca, timeoutMs = PROBE_TIMEOUT_MS } = {}) {
  const target = parseOrigin(origin);
  if (!target) throw new TypeError(`probeHealthPaths needs an origin, got ${JSON.stringify(origin)}`);
  const proxyOptions = { config: { origins: [target.origin], allow_remote: false, allow_remote_mutation: false, read_only: true } };
  if (lookup !== undefined) proxyOptions.lookup = lookup;
  const proxy = await startProxy(proxyOptions);
  try {
    for (const p of HEALTH_PATHS) {
      const url = `${target.origin}${p}`;
      const r = await getThroughProxy(url, { proxyPort: proxy.port, ca, timeoutMs });
      if (r.status !== null && r.status >= 200 && r.status < 300 && !r.blocked) return { url, status: r.status };
    }
    return null;
  } finally {
    await proxy.close();
  }
}
