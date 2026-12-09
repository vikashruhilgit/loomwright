// runner/action-responses.mjs — the recorder of the requests a page's own actions set off, and the
// one home of the `wait_response` matcher. `selvedge run` (runner/execute.mjs) uses it to catch the
// response a click or a submit caused; `selvedge snapshot` (lib/snapshot.mjs) can list the requests
// each prefix action set off (requests()).
//
//   armActionResponses(page, { watch, bodyWaitMs })
//       subscribes to the page's own request / response / requestfailed events ONCE, before the
//       first step runs, so a response that arrives before a wait_response step starts is still
//       caught. Every http(s) request is tagged with the index of the last step passed to mark()
//       before it started (-1 before any). Nothing is ever sent: the recorder only observes.
//       `watch` is the criterion's wait_response steps ({method, url}); the reply of a response one
//       of them matches is read as it arrives (a later navigation could drop its body), each part
//       within bodyWaitMs (the step timeout; see the body paragraph below).
//       → { mark(index), wait({ method, url, after, timeoutMs, blocks }), requests() }
//   mark(index)       the step at `index` (an action) is about to start
//   wait(...)         the response of the first matching request (by request start order) that
//                     started at or after the step `after` and did not fail, waiting up to timeoutMs
//                     for it → { reply, matched, path }: reply is null when that request did not
//                     answer in time, even when a later-started match did (a later response read
//                     then reads no value); matched counts the matching responses at the end of the wait;
//                     path is the caught URL's path (never its query). A response the guard's proxy
//                     answered (403 + its X-Selvedge-Blocked header) throws GuardRefusal: it is not
//                     the app's reply. So does a matching request the route layer refused (on its
//                     own URL or on a redirect hop it set off), once no matching request that did not
//                     fail is left to wait on: at once, never only at the deadline.
//   requests()        [{ step, method, path, status }] for every request a marked step set off, in
//                     start order (status null until its response came). No body, header or query.
//
// A caught reply has the shape of a request step's (steps.mjs sendRequest), so every response_* read
// applies unchanged: { status, text, content_type, headers, truncated, set_cookie, body }. text is
// cut at RESPONSE_TEXT_CAP (truncated: true past it); headers hold lower-cased names, at most
// RESPONSE_HEADERS_CAP, and never HIDDEN_REPLY_HEADERS (Set-Cookie, Cookie, Authorization), so a
// caught reply reads what an in-page fetch would. set_cookie maps each cookie name the response set
// to its summary (setCookieSummaries: `set` plus the flags present, never the value). body classifies
// the text (bodyClass): json, not_json, empty or truncated — the wait_response evidence record names
// it, so a response_json read that reads no value says why.
// The body is read within bodyWaitMs, never without a bound: Chromium finishes a fetch reply only
// once page code reads its body (Playwright 1.65.1: Response.text() on the reply of a fetch whose
// caller reads only `status` never resolves), and a redirect has no body to read. A body not read
// whole is `truncated` (truncated: true, text ''): what is held is not the whole body, so every body
// read of it reads no value, as for a reply cut at the cap; its status and headers stay readable.
//
// Node >= 18, standard library only (Playwright is the caller's; never imported here).
import { BLOCKED_HEADER } from './proxy.mjs';
import { GUARD_REASONS, GuardRefusal, RESPONSE_HEADERS_CAP, RESPONSE_TEXT_CAP } from './steps.mjs';

// The reply headers a caught reply never holds (page code never sees them on a fetch reply).
export const HIDDEN_REPLY_HEADERS = Object.freeze(['set-cookie', 'cookie', 'authorization']);
// What a caught body is (the wait_response evidence record's `body`).
export const BODY_CLASSES = Object.freeze(['json', 'not_json', 'empty', 'truncated']);
// The SameSite values a summary names (any other value is left out, never echoed).
const SAME_SITE = Object.freeze({ strict: 'Strict', lax: 'Lax', none: 'None' });
const POLL_MS = 50;
// bodyWaitMs when the caller names none (the snapshot's and the run's default step timeout).
export const DEFAULT_BODY_WAIT_MS = 5000;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// p, or a rejection once ms have passed (the timer is cleared either way).
function within(p, ms) {
  let timer = null;
  const late = new Promise((_, reject) => {
    timer = setTimeout(() => reject(new Error(`no answer within ${ms} ms`)), ms);
  });
  return Promise.race([p, late]).finally(() => clearTimeout(timer));
}

const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

function parseHttpUrl(u) {
  try {
    const x = new URL(u);
    return x.protocol === 'http:' || x.protocol === 'https:' ? x : null;
  } catch {
    return null;
  }
}

// pathOf(url) → the URL's path (no origin, no query, no fragment), or null.
export function pathOf(url) {
  const u = parseHttpUrl(url);
  return u ? u.pathname : null;
}

// urlPatternMatches(pattern, url) → true when url has the pattern's origin and its path matches the
// pattern's path, where `*` stands for any run of characters within one path segment. Both queries
// are ignored.
export function urlPatternMatches(pattern, url) {
  const p = parseHttpUrl(pattern);
  const u = parseHttpUrl(url);
  if (!p || !u || p.origin !== u.origin) return false;
  return new RegExp(`^${p.pathname.split('*').map(escapeRe).join('[^/]*')}$`).test(u.pathname);
}

// setCookieSummaries(values) → { <cookie name>: <summary> } for a response's Set-Cookie header
// values: `set`, then `HttpOnly`, `Secure` and `SameSite=<Strict|Lax|None>` when present, joined by
// `; ` (`set; HttpOnly; SameSite=Lax`). The cookie's value and its other attributes are never part
// of it. A name set twice keeps its last header (as the browser does).
export function setCookieSummaries(values) {
  const out = Object.create(null);
  for (const raw of Array.isArray(values) ? values : []) {
    const parts = String(raw).split(';');
    const eq = parts[0].indexOf('=');
    const name = eq > 0 ? parts[0].slice(0, eq).trim() : '';
    if (name === '') continue;
    let httpOnly = false;
    let secure = false;
    let sameSite = null;
    for (const attr of parts.slice(1)) {
      const cut = attr.indexOf('=');
      const key = (cut < 0 ? attr : attr.slice(0, cut)).trim().toLowerCase();
      if (key === 'httponly') httpOnly = true;
      else if (key === 'secure') secure = true;
      else if (key === 'samesite') sameSite = SAME_SITE[(cut < 0 ? '' : attr.slice(cut + 1)).trim().toLowerCase()] || null;
    }
    const flags = ['set'];
    if (httpOnly) flags.push('HttpOnly');
    if (secure) flags.push('Secure');
    if (sameSite) flags.push(`SameSite=${sameSite}`);
    out[name] = flags.join('; ');
  }
  return out;
}

// bodyClass(text) → empty (no text), truncated (past RESPONSE_TEXT_CAP), json, or not_json.
export function bodyClass(text) {
  const t = typeof text === 'string' ? text : '';
  if (t === '') return 'empty';
  if (t.length > RESPONSE_TEXT_CAP) return 'truncated';
  try {
    JSON.parse(t);
    return 'json';
  } catch {
    return 'not_json';
  }
}

// The reply of one Playwright Response (the header). Never rejects, and each part is read within
// waitMs: a part that cannot be read is left out, and a body not read whole is truncated.
async function captureReply(res, waitMs) {
  let all = {};
  try {
    all = await within(res.allHeaders(), waitMs);
  } catch {
    try {
      all = res.headers();
    } catch {
      all = {};
    }
  }
  let cookies = [];
  try {
    cookies = await within(res.headerValues('set-cookie'), waitMs);
  } catch {
    cookies = [];
  }
  let text = '';
  let whole = true;
  try {
    text = await within(res.text(), waitMs);
  } catch {
    text = '';
    whole = false;
  }
  const headers = {};
  let n = 0;
  for (const [k, v] of Object.entries(all || {})) {
    const name = String(k).toLowerCase();
    if (HIDDEN_REPLY_HEADERS.includes(name)) continue;
    if (n < RESPONSE_HEADERS_CAP) headers[name] = String(v);
    n += 1;
  }
  const truncated = !whole || text.length > RESPONSE_TEXT_CAP;
  return {
    status: res.status(),
    text: truncated ? text.slice(0, RESPONSE_TEXT_CAP) : text,
    content_type: typeof headers['content-type'] === 'string' ? headers['content-type'] : null,
    headers,
    truncated,
    set_cookie: setCookieSummaries(cookies),
    body: whole ? bodyClass(text) : 'truncated',
  };
}

// armActionResponses(page, { watch, bodyWaitMs }) → the recorder (the header).
export function armActionResponses(page, { watch = [], bodyWaitMs = DEFAULT_BODY_WAIT_MS } = {}) {
  const entries = [];
  const byRequest = new Map();
  let current = -1;
  const watched = (e) => watch.some((w) => w && w.method === e.method && urlPatternMatches(w.url, e.url));

  page.on('request', (r) => {
    const url = r.url();
    if (!parseHttpUrl(url)) return;
    const e = { step: current, method: r.method(), url, response: null, failed: false, caught: null };
    entries.push(e);
    byRequest.set(r, e);
  });
  page.on('response', (res) => {
    const e = byRequest.get(res.request());
    if (!e) return;
    e.response = res;
    if (watched(e)) e.caught = captureReply(res, bodyWaitMs);
  });
  page.on('requestfailed', (r) => {
    const e = byRequest.get(r);
    if (e) e.failed = true;
  });

  const mark = (index) => {
    current = index;
  };

  // The one candidate rule: the earliest-started matching request that has not failed. A failed
  // request (network error, or one the route layer refused) never answers, so it is not a candidate
  // and the next one by start order is; a refusal is reported only when nothing is read: as soon as
  // no candidate is left (a refused request never answers, so waiting out the deadline adds nothing),
  // and at the deadline when the candidate left did not answer in time.
  // Nothing else is ever read: when that candidate has not answered by the deadline, a later-started
  // match that did answer is NOT read in its place (it is not the response the action caused first).
  const wait = async ({ method, url, after = -1, timeoutMs = 0, blocks = null }) => {
    const matches = (e) => e.step >= after && e.method === method && urlPatternMatches(url, e.url);
    const answered = () => entries.filter((e) => matches(e) && e.response).length;
    // A matching request the route layer refused (the guard's, not the app's, answer) → GuardRefusal.
    // The block names the request's own URL, or — a refused redirect hop — the hop it was redirected
    // from (redirectedFrom) and the URL the page requested (requestUrl, the same on every hop).
    const refusal = () => {
      if (!Array.isArray(blocks)) return null;
      const refused = entries.filter((e) => matches(e) && e.failed)
        .map((e) => blocks.find((b) => b && GUARD_REASONS.includes(b.reason)
          && (b.url === e.url || b.redirectedFrom === e.url || b.requestUrl === e.url))).find(Boolean);
      return refused ? new GuardRefusal(refused.reason, `${method} ${pathOf(refused.url) || '/'}: the guard refused it (${refused.reason}, ${refused.layer} layer)`) : null;
    };
    const deadline = Date.now() + Math.max(0, timeoutMs);
    let chosen = null;
    for (;;) {
      const first = entries.find((e) => matches(e) && !e.failed) || null;
      if (first !== null && first.response) {
        chosen = first;
        break;
      }
      if (first === null) {
        // no candidate left to wait on: a refusal is the answer now, not at the deadline
        const refused = refusal();
        if (refused) throw refused;
      }
      if (Date.now() >= deadline) break; // the first candidate (if any) did not answer in time
      await sleep(POLL_MS);
    }
    if (chosen === null) {
      const refused = refusal();
      if (refused) throw refused;
      return { reply: null, matched: answered(), path: null };
    }
    if (!chosen.caught) chosen.caught = captureReply(chosen.response, bodyWaitMs);
    const reply = await chosen.caught;
    const blocked = reply.status === 403 ? reply.headers[BLOCKED_HEADER.toLowerCase()] : undefined;
    if (GUARD_REASONS.includes(blocked)) {
      throw new GuardRefusal(blocked, `${method} ${pathOf(chosen.url) || '/'}: the guard refused it (${blocked}, proxy layer)`);
    }
    return { reply, matched: answered(), path: pathOf(chosen.url) };
  };

  const requests = () => entries.filter((e) => e.step >= 0).map((e) => ({
    step: e.step,
    method: e.method,
    path: pathOf(e.url),
    status: e.response ? e.response.status() : null,
  }));

  return { mark, wait, requests };
}
