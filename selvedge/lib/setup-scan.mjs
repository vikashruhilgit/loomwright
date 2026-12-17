// setup-scan.mjs — the read-only fact gathering behind `selvedge setup scan` (setup.mjs wires the
// command, decides the questions and does every write). Nothing here writes a file, and no model
// runs in it.
//
// What it gathers, each fact with an `evidence` string:
//   configState   the existing selvedge.json: absent / valid (its values as the validator normalizes
//                 them, the file as written, and the sha256 of its bytes) / invalid (the reason)
//   originFact    the port (detectPort, env.mjs) and the one origin setup works on: --origin when
//                 given, else the existing file's first origin, else the answered origin, else
//                 http://localhost:<port>
//   appFacts      whether the app answers and its ready URL. Every GET goes through the guard proxy
//                 (runner/proxy.mjs) under a read_only config that lists that origin and, when an
//                 existing ready.url lives on another origin that is local or confirmed, that one
//                 too. An origin that is remote and not confirmed gets NO request. An existing
//                 ready.url is tried first (one GET); then a local origin gets probeHealthPaths, and
//                 a confirmed remote one the same HEALTH_PATHS through a proxy that allows it
//                 (probeHealthPaths builds a local-only proxy, whose refusal would read as "no
//                 health path answers"). A reply the guard itself gave (`blocked`) is never an
//                 answer of the app: the thing asked for is then "not checked" — the app when it
//                 was the root, an existing ready.url kept as it is (`ready.kept`), a health path.
//                 So is an existing ready.url on another origin than the scanned one that gave no
//                 answer: nothing showed that origin's app is running.
//   envFacts      `.env` and `.env.*` at the repo root and one directory below (never under
//                 node_modules or .git) and top-level `config/*.json`: KEY NAMES only, plus a host
//                 for a key whose name ends in one of HOST_SUFFIXES, and for no other key — for a
//                 URL value (a leading `jdbc:` set aside, and a `;name=value` tail after the host
//                 cut off: urlHostPart) only `new URL(value).hostname` (never userinfo, path or
//                 query), and only when that is an address or shaped like a host (emittableHost),
//                 for a bare value only what follows its last `@` and is shaped like a
//                 host (leadingHost), for a `name=value` connection string only its `host=` or
//                 `server=` pair when that is shaped like a host (dsnHost); anything else is left
//                 out, so no emitted host holds a `;`, `=`, `@` or white space. Among those keys,
//                 a non-local host under a key naming a data store (DATA_KEY), or in a value that
//                 is itself a data-store address (a `jdbc:` URL, a connection string with a host
//                 pair: dataStoreValue), is the reason setup proposes "read_only": true. Honest
//                 limit: a data-store address under any other key name (DB_CONNECTION, DATABASE)
//                 is not seen as a host.
//                 The values themselves are returned beside the facts, in memory only, so
//                 `setup propose` can redact them from the scout's report; they are never part of
//                 the facts. Each value is returned in every form it can be quoted in
//                 (secretForms): whole, each line of a multi-line value, with its backslash
//                 escapes resolved, the userinfo of a URL, a `jdbc:` URL or a `user:pass@host`
//                 value (the pair, the name, the password; as written and percent-decoded), and
//                 what follows the `=` of each `name=value` pair in it (pairs split on `?`, `&`,
//                 `;`, `#` and white space: a URL's query, a connection string; never a host
//                 pair's). An env line is `KEY=value` or `KEY: value`; a value in quotes loses
//                 them whether or not a comment follows, and an unquoted value also gives what
//                 precedes its first `#` (where dotenv ends it). A JSON file gives every string
//                 and number in it, inside arrays and at any depth. Honest limit: these forms are
//                 the whole list — any other part of a value (a path segment, a pair value in
//                 quotes, half a token) is not redacted. A file that is a link, too large or
//                 not readable as its kind is not read: it is counted, named in the evidence, and
//                 its values are NOT redacted (they are not known). No parse error text is kept
//                 either (it can quote the file).
//   pastRunFacts  .selvedge/runs.jsonl (readRunsLog) and, for the run ids it names, each run
//                 folder's verdict.json and plan.json: a pattern seen in REPEAT_MIN or more runs
//                 becomes a suggestion listing those run ids. A run folder that is missing or
//                 unreadable is skipped and counted.
//
// Honest limit: this decides what the CLI emits. An agent with a shell can still read any file the
// user can; "key names and hosts only" is a rule for this module's output, not a sandbox.
//
// Node >= 18, standard library only.
import { createHash } from 'node:crypto';
import { lstatSync, readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { CONFIG_FILE, EnvError, REASONS, isLocalOrigin, validateConfig } from './env-config.mjs';
import { detectPort } from './env.mjs';
import { RUN_FILES, RUN_ID_PATTERN, readRunsLog, runsRoot } from './plan-runs.mjs';
import { startProxy } from './runner/proxy.mjs';
import { HEALTH_PATHS, PROBE_TIMEOUT_MS, getThroughProxy, probeHealthPaths } from './runner/ready.mjs';
import { RUN_EVENT, VERDICTS, VERDICT_FILE } from './verdict.mjs';

// The config states a scan reports.
export const CONFIG_STATES = Object.freeze({ absent: 'absent', valid: 'valid', invalid: 'invalid' });
// A key whose NAME ends in one of these may have its host emitted (never its value).
export const HOST_SUFFIXES = Object.freeze(['HOST', 'HOSTNAME', 'URL', 'URI', 'ENDPOINT', 'SERVER', 'ADDR', 'ADDRESS', 'DSN']);
const HOST_KEY = new RegExp(`(?:${HOST_SUFFIXES.join('|')})$`, 'i');
// A key naming a data store: one of these words at the start of the name or after a separator
// (DB_HOST, PGHOST, database.url). A camelCase word inside a name (appDbHost) is not seen.
const DATA_KEY = /(?:^|[^a-z])(?:db|database|pg|postgres|mysql|mongo|redis|rds)/i;
const LOCAL_HOSTS = Object.freeze(['localhost', '127.0.0.1', '::1', '[::1]']);
// The files a scan reads, and the folders it never enters.
const ENV_FILE = /^\.env(?:\..+)?$/;
const SKIP_DIRS = Object.freeze(['node_modules', '.git']);
const CONFIG_DIR = 'config';
// A file over this size is skipped and counted (an env or config file is small).
const MAX_FACT_FILE_BYTES = 256 * 1024;
// An env value shorter than this is never redacted from a report (it would match everywhere).
export const SECRET_MIN_LENGTH = 8;
// The most lines one quoted env value spans (a PEM key is well under it).
const MAX_VALUE_LINES = 200;
// The deepest object of a JSON config file whose key names are listed (its values are read at any depth).
const JSON_KEY_DEPTH = 6;
// A bare one-word host (`db`, `redis-1`) is at most this long and holds at most this many digits:
// a longer or more numeric word is as likely a token as a host, and is left out.
const MAX_BARE_LABEL = 32;
const MAX_BARE_LABEL_DIGITS = 4;
// "Repeated": a pattern seen in this many runs or more.
export const REPEAT_MIN = 2;
// A not_planned detail that names an HTTP status code.
const STATUS_CODE = /\b[1-5][0-9]{2}\b/;

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function isLocalHost(host) {
  return LOCAL_HOSTS.includes(String(host).toLowerCase());
}

// sha256Of(file) → the hex sha256 of the file's bytes, or null when there is no such file.
export function sha256Of(file) {
  let bytes;
  try {
    bytes = readFileSync(file);
  } catch (e) {
    if (e && e.code === 'ENOENT') return null;
    throw e;
  }
  return createHash('sha256').update(bytes).digest('hex');
}

// ---- the existing selvedge.json ------------------------------------------------------------------
// configState(root) → { state, sha256, values, raw, reason, evidence }. `values` is the normalized
// config (validateConfig), `raw` the file as written (so an edit keeps every other key as it was).
export function configState(root) {
  const file = path.join(root, CONFIG_FILE);
  let bytes;
  try {
    bytes = readFileSync(file);
  } catch (e) {
    if (e && e.code === 'ENOENT') {
      return { state: CONFIG_STATES.absent, sha256: null, values: null, raw: null, reason: null, evidence: `no ${CONFIG_FILE} at ${root}` };
    }
    return { state: CONFIG_STATES.invalid, sha256: null, values: null, raw: null, reason: `cannot read ${file}: ${e && e.code ? e.code : 'read failed'}`, evidence: file };
  }
  const sha256 = createHash('sha256').update(bytes).digest('hex');
  const evidence = `${file} (sha256 ${sha256})`;
  let raw;
  try {
    raw = JSON.parse(bytes.toString('utf8'));
  } catch (e) {
    return { state: CONFIG_STATES.invalid, sha256, values: null, raw: null, reason: `${REASONS.config_invalid_json}: ${e && e.message}`, evidence };
  }
  try {
    return { state: CONFIG_STATES.valid, sha256, values: validateConfig(raw), raw, reason: null, evidence };
  } catch (e) {
    if (!(e instanceof EnvError)) throw e;
    return { state: CONFIG_STATES.invalid, sha256, values: null, raw: null, reason: `${e.reason}: ${e.message}`, evidence };
  }
}

// ---- port and origin -----------------------------------------------------------------------------
// originFact({ root, flag, config, answered }) → { port: { value, evidence }, origin: { value,
// local, evidence } }. `flag` is --origin (already checked by the caller), `answered` the recorded
// answer to the origin question.
export function originFact({ root, flag = null, config, answered = null }) {
  const detected = detectPort(root);
  const port = detected
    ? { value: detected.port, evidence: `${detected.from} names port ${detected.port}` }
    : { value: null, evidence: 'no --port, -p or PORT= in package.json scripts.dev or scripts.start' };
  let origin;
  if (flag !== null) origin = { value: flag, evidence: '--origin' };
  else if (config.state === CONFIG_STATES.valid) origin = { value: config.values.origins[0], evidence: `${CONFIG_FILE} lists it first` };
  else if (answered !== null) origin = { value: answered, evidence: 'your answer to the origin question' };
  else if (detected) origin = { value: `http://localhost:${detected.port}`, evidence: port.evidence };
  else origin = { value: null, evidence: `${port.evidence}, and no valid ${CONFIG_FILE}` };
  return { port, origin: { value: origin.value, local: origin.value === null ? null : isLocalOrigin(origin.value), evidence: origin.evidence } };
}

// ---- the running app -----------------------------------------------------------------------------
function remoteNotChecked(origin) {
  return {
    app: { answers: null, evidence: `${origin} is remote and not confirmed, so no request was sent to it` },
    ready: { url: null, status: null, evidence: 'not checked: the remote origin is not confirmed' },
  };
}

const answered2xx = (r) => r.status !== null && r.status >= 200 && r.status < 300 && !r.blocked;

// The origin of an http(s) URL, or null.
function urlOrigin(url) {
  try {
    const u = new URL(url);
    return u.protocol === 'http:' || u.protocol === 'https:' ? u.origin : null;
  } catch {
    return null;
  }
}

// An existing ready.url that could not be checked: it stays as it is (setup.mjs reads `kept`).
function readyKept(why) {
  return { ready: { url: null, status: null, kept: true, evidence: `not checked: ${why}, so it stays as it is` }, unchecked: [`the existing ready.url (${why})`] };
}

// One GET of the origin's root, then the ready URL. Returns { app, ready, unchecked? }; sends
// nothing to an origin that is absent, or remote and not confirmed. A reply the guard gave
// (`blocked`) is never read as the app's answer.
async function reach({ origin, existingReady, session, confirmedRemote, proxyOptions }) {
  if (origin === null) {
    return {
      app: { answers: null, evidence: 'no origin was found, so no request was sent' },
      ready: { url: null, status: null, evidence: 'not checked: no origin' },
    };
  }
  if (!isLocalOrigin(origin) && !confirmedRemote(session, origin)) return remoteNotChecked(origin);
  const remote = !isLocalOrigin(origin);
  // An existing ready.url may live on another origin the file lists: the guard lets it through
  // only when that origin is local or confirmed too, and otherwise refuses it (not checked, below).
  const readyOrigin = existingReady ? urlOrigin(existingReady.url) : null;
  const elsewhere = readyOrigin !== null && readyOrigin !== urlOrigin(origin);
  const readyRemote = elsewhere && !isLocalOrigin(readyOrigin);
  const readyListed = elsewhere && (!readyRemote || confirmedRemote(session, readyOrigin));
  const config = {
    origins: readyListed ? [origin, readyOrigin] : [origin],
    allow_remote: remote || (readyListed && readyRemote),
    allow_remote_mutation: false,
    read_only: true,
  };
  const proxy = await startProxy({ config, ...proxyOptions });
  try {
    const get = (url) => getThroughProxy(url, { proxyPort: proxy.port, ca: proxyOptions.ca, timeoutMs: PROBE_TIMEOUT_MS });
    const root = await get(`${origin}/`);
    if (root.blocked) {
      return {
        app: { answers: null, evidence: `the guard refused ${origin} (${root.blocked}), so the app was not reached` },
        ready: { url: null, status: null, evidence: 'not checked: the app was not reached' },
      };
    }
    if (root.status === null) {
      return {
        app: { answers: false, evidence: `GET ${origin}/ got no answer: the app is not running there` },
        ready: { url: null, status: null, evidence: 'not checked: the app does not answer' },
      };
    }
    const app = { answers: true, evidence: `GET ${origin}/ answered ${root.status}` };
    let before = '';
    if (existingReady) {
      const r = await get(existingReady.url);
      if (r.blocked) return { app, ...readyKept(`the guard refused ${existingReady.url} (${r.blocked})`) };
      if (elsewhere && r.status === null) {
        return { app, ...readyKept(`${existingReady.url} is on another origin than the one scanned (${origin}) and gave no answer`) };
      }
      if (r.status === existingReady.status) {
        return { app, ready: { url: existingReady.url, status: r.status, evidence: `the existing ready.url answered ${r.status}` } };
      }
      before = `the existing ready.url ${existingReady.url} ${r.status === null ? 'did not answer' : `answered ${r.status}`}; `;
    }
    if (!remote) {
      const found = await probeHealthPaths({ origin });
      if (found !== null) return { app, ready: { url: found.url, status: found.status, evidence: `${before}GET ${found.url} answered ${found.status}` } };
    } else {
      let refused = null;
      for (const p of HEALTH_PATHS) {
        const r = await get(`${origin}${p}`);
        if (answered2xx(r)) return { app, ready: { url: `${origin}${p}`, status: r.status, evidence: `${before}GET ${origin}${p} answered ${r.status}` } };
        if (r.blocked && refused === null) refused = `the guard refused ${origin}${p} (${r.blocked})`;
      }
      if (refused !== null) {
        return { app, ready: { url: null, status: null, evidence: `${before}not checked: ${refused}` }, unchecked: [`ready URL (${refused})`] };
      }
    }
    return { app, ready: { url: null, status: null, evidence: `${before}none of ${HEALTH_PATHS.join(', ')} answered 2xx` } };
  } finally {
    await proxy.close();
  }
}

// appFacts({ origin, existingReady, session, confirmedRemote, proxyOptions }) → { app, ready,
// notChecked }. `confirmedRemote(session, origin)` is setup.mjs's check (the session's answers and
// the existing file are its business, not this module's). `proxyOptions` ({ lookup, dial, ca }) is
// programmatic only: tests inject it, the CLI never does.
export async function appFacts({ origin, existingReady = null, session, confirmedRemote, proxyOptions = {} }) {
  const notChecked = [];
  const { app, ready, unchecked = [] } = await reach({ origin, existingReady, session, confirmedRemote, proxyOptions });
  notChecked.push(...unchecked);
  // Without an answering app nothing of it can be looked at: say so rather than report nothing.
  if (app.answers !== true) {
    notChecked.push('ready URL', 'pages', 'sign-in marker', 'API calls');
  }
  return { app, ready, notChecked };
}

// ---- env and config files ------------------------------------------------------------------------
// The text of a small regular file, or null (a link, a folder, too large, unreadable).
function smallFile(file) {
  try {
    const st = lstatSync(file);
    if (!st.isFile() || st.size > MAX_FACT_FILE_BYTES) return null;
    return readFileSync(file, 'utf8');
  } catch {
    return null;
  }
}

function names(dir) {
  try {
    return readdirSync(dir, { withFileTypes: true });
  } catch {
    return [];
  }
}

// The index of the quote that closes a value opened with `quote`, or -1. Inside "…" and `…` a
// backslash escapes the next character; inside '…' nothing does.
function closingQuote(text, quote) {
  if (quote === "'") return text.indexOf(quote);
  for (let i = 0; i < text.length; i += 1) {
    if (text[i] === '\\') i += 1;
    else if (text[i] === quote) return i;
  }
  return -1;
}

// `KEY=value` and `KEY: value` entries (an optional `export`): { key, value, extra? }. A value in
// quotes loses them whether or not a ` # comment` follows, and may run over several lines; an
// unquoted one loses a trailing ` # comment`. `extra` holds text that may be the value in another
// reading (what follows a closing quote and is not a comment; what precedes the first `#` of an
// unquoted value, where dotenv ends it): it is only ever redacted, never emitted.
function envEntries(text) {
  const entries = [];
  const lines = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i += 1) {
    const m = lines[i].match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.-]*)(?:\s*=\s*|:\s+)(.*)$/);
    if (!m) continue;
    const key = m[1];
    const rest = m[2].trim();
    const quote = ['"', "'", '`'].includes(rest[0]) ? rest[0] : null;
    if (quote === null) {
      const value = rest.replace(/\s+#.*$/, '');
      const hash = value.indexOf('#');
      entries.push({ key, value, extra: hash > 0 ? [value.slice(0, hash).trim()] : [] });
      continue;
    }
    // The closing quote: on this line, or on one of the next MAX_VALUE_LINES.
    const body = [rest.slice(1)];
    let end = closingQuote(body[0], quote);
    let last = i;
    while (end === -1 && last + 1 < lines.length && last - i < MAX_VALUE_LINES) {
      last += 1;
      body.push(lines[last]);
      end = closingQuote(lines[last], quote);
    }
    if (end === -1) {
      // never closed: the one line without its opening quote (the next lines are read as lines)
      entries.push({ key, value: rest.slice(1) });
      continue;
    }
    i = last;
    const closing = body.pop();
    const tail = closing.slice(end + 1).trim();
    entries.push({ key, value: [...body, closing.slice(0, end)].join('\n'), extra: tail === '' || tail.startsWith('#') ? [] : [tail] });
  }
  return entries;
}

// Every string and number inside a JSON value, at any depth (iterative: a file can nest deeply).
function leaves(value) {
  const found = [];
  const stack = [value];
  while (stack.length) {
    const v = stack.pop();
    if (typeof v === 'string') found.push(v);
    else if (typeof v === 'number' && Number.isFinite(v)) found.push(String(v));
    else if (Array.isArray(v)) stack.push(...v);
    else if (isPlainObject(v)) stack.push(...Object.values(v));
  }
  return found;
}

// Every key of a JSON object as { key: 'a.b', value, extra? }: `value` is the string a key holds
// (else null). Key names are listed down to JSON_KEY_DEPTH objects and never inside an array; what
// an array, a deeper object or a number holds is in `extra`, which is only ever redacted.
function jsonEntries(value, prefix = '', depth = 0) {
  if (!isPlainObject(value)) return [];
  const entries = [];
  for (const [k, v] of Object.entries(value)) {
    const key = prefix === '' ? k : `${prefix}.${k}`;
    if (typeof v === 'string') entries.push({ key, value: v });
    else if (isPlainObject(v) && depth < JSON_KEY_DEPTH) entries.push(...jsonEntries(v, key, depth + 1));
    else entries.push({ key, value: null, extra: leaves(v) });
  }
  return entries;
}

const URL_VALUE = /^[a-z][a-z0-9+.-]*:\/\//i;
// `jdbc:postgresql://…` is a URL behind one more prefix: it is set aside before a value is read.
const JDBC_PREFIX = /^jdbc:/i;
const withoutJdbc = (value) => value.replace(JDBC_PREFIX, '');
// What separates the `name=value` pairs of a URL's query or of a connection string.
const PAIR_SEPARATORS = /[?&;#\s]+/;
// The pair of a connection string that names its host (`host=db.internal port=5432 …`).
const HOST_PAIR = /^(?:host|server)=(.+)$/i;

// The userinfo of a URL, a `jdbc:` URL or a bare `user:pass@host` value (what precedes the last
// `@` of its authority), or null.
function userinfoOf(value) {
  const authority = withoutJdbc(value).replace(URL_VALUE, '').split(/[/?#]/)[0];
  const at = authority.lastIndexOf('@');
  return at > 0 ? authority.slice(0, at) : null;
}

// True for a name shaped like a host: dot-separated labels of letters, digits and inner hyphens,
// in one case (a mixed-case run is a token). A one-label name must also be short and mostly
// letters. Honest limit: a lower-case token with a dot in it still passes.
function hostShaped(name) {
  if (name.length > 253) return false;
  if (name !== name.toLowerCase() && name !== name.toUpperCase()) return false;
  const labels = name.split('.');
  if (!labels.every((l) => /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i.test(l))) return false;
  if (labels.length > 1) return true;
  return name.length <= MAX_BARE_LABEL && (name.match(/[0-9]/g) || []).length <= MAX_BARE_LABEL_DIGITS;
}

// The host of a bare value: what follows its last `@` (userinfo is never emitted), when that is an
// IPv6 address or a host-shaped name that ends the value or is followed by `:<port>` or a path.
// null for anything else.
function leadingHost(value) {
  const info = userinfoOf(value);
  const rest = info === null ? value : value.slice(info.length + 1);
  const bracketed = rest.match(/^\[[0-9a-f:.]+\]/i);
  if (bracketed) return bracketed[0];
  if (/^(?:[0-9a-f]{0,4}:){2,7}[0-9a-f]{0,4}$/i.test(rest)) return rest; // a bare IPv6 address
  const m = rest.match(/^([A-Za-z0-9](?:[A-Za-z0-9.-]{0,252}[A-Za-z0-9])?)(?:$|\/|:[0-9]{1,5}(?:$|\/))/);
  return m && hostShaped(m[1]) ? m[1] : null;
}

// The host a `name=value` connection string names in its `host=` or `server=` pair (pairs split
// on `;` and white space), when that is shaped like a host; else null.
function dsnHost(value) {
  for (const pair of value.split(/[;\s]+/)) {
    const m = pair.match(HOST_PAIR);
    const host = m ? leadingHost(m[1]) : null;
    if (host !== null) return host;
  }
  return null;
}

// True for a value that is itself the address of a data store by its shape: a `jdbc:` URL, or a
// connection string with a host pair. It is asked only about a key that gave a host (hostsOf), so
// a key whose name ends in none of HOST_SUFFIXES is never a data store by this.
function dataStoreValue(value) {
  return JDBC_PREFIX.test(value) || (!URL_VALUE.test(value) && dsnHost(value) !== null);
}

// The part of a URL value its host is read from. `scheme://host;name=value;…` (SQL Server's JDBC
// form) parses to ONE hostname holding every pair, so a `;` in the authority ends the value there.
// null when the authority holds both a `;` and an `@`: user info with a `;` in it and a pair tail
// with an `@` in it cannot be told apart, so no host is read.
function urlHostPart(value) {
  const authority = value.replace(URL_VALUE, '').split(/[/?#]/)[0];
  if (!authority.includes(';')) return value;
  return authority.includes('@') ? null : value.slice(0, value.indexOf(';'));
}

// True for a parsed URL hostname that may be emitted: a bracketed IPv6 address, or a name shaped
// like a host (an IPv4 address is one). A hostname of a non-special scheme can hold anything
// (`scheme://token=…`), and in mixed case it is kept as written: neither is emitted.
function emittableHost(hostname) {
  return /^\[[0-9a-f:.]+\]$/i.test(hostname) || hostShaped(hostname);
}

// The host each host-named key gives: { key, host } (the value itself is never kept). Every host
// it returns is an address or shaped like a host: never a value, a pair or user info.
function hostsOf(entries) {
  const hosts = [];
  for (const { key, value: written } of entries) {
    if (typeof written !== 'string' || written === '' || !HOST_KEY.test(key)) continue;
    const unprefixed = withoutJdbc(written);
    if (URL_VALUE.test(unprefixed)) {
      const value = urlHostPart(unprefixed);
      try {
        if (value === null || !emittableHost(new URL(value).hostname)) continue;
        hosts.push({ key, host: new URL(value).hostname });
      } catch {
        // not a URL after all: left out
      }
    } else {
      const bare = leadingHost(unprefixed) ?? dsnHost(unprefixed);
      if (bare !== null) hosts.push({ key, host: bare });
    }
  }
  return hosts;
}

const percentDecoded = (text) => {
  try {
    return decodeURIComponent(text);
  } catch {
    return text;
  }
};
// "…" escapes resolved: \n, \r, \t, and any other escaped character as itself.
const unescaped = (text) => text.replace(/\\(.)/g, (_, c) => ({ n: '\n', r: '\r', t: '\t' }[c] || c));

// secretForms(value) → the forms of a value that are redacted from a report: the value, its
// backslash escapes resolved, each line of a multi-line value, the userinfo of a URL, a `jdbc:` URL
// or a `user:pass@host` value (the pair, the name, the password), and what follows the `=` of each
// `name=value` pair in it (PAIR_SEPARATORS; a host pair's value is a host, not a secret) — the
// last two as written and percent-decoded. This is the whole list: no other part of a value is a
// form.
export function secretForms(value) {
  const forms = new Set([value]);
  if (value.includes('\\')) forms.add(unescaped(value));
  for (const form of [...forms]) {
    if (/[\r\n]/.test(form)) for (const line of form.split(/\r?\n/)) forms.add(line.trim());
  }
  const info = userinfoOf(value);
  if (info !== null) {
    const colon = info.indexOf(':');
    const parts = colon === -1 ? [info] : [info, info.slice(0, colon), info.slice(colon + 1)];
    for (const part of parts) forms.add(part).add(percentDecoded(part));
  }
  for (const pair of value.split(PAIR_SEPARATORS)) {
    const eq = pair.indexOf('=');
    if (eq < 1 || HOST_PAIR.test(pair)) continue;
    const held = pair.slice(eq + 1);
    forms.add(held).add(percentDecoded(held));
  }
  return [...forms];
}

// True when `value` is nothing but a scheme, `host` and a port: it then says no more than the host.
// `host` is one hostsOf emitted, so it holds no `;` or `=`: a value with pairs never matches, and
// goes into the redaction set.
function onlyHost(value, host) {
  const rest = withoutJdbc(value).replace(URL_VALUE, '');
  for (const tail of ['', '/']) {
    const before = tail === '' ? rest : rest.endsWith(tail) ? rest.slice(0, -tail.length) : null;
    if (before === host) return true;
    if (before !== null && before.startsWith(`${host}:`) && /^[0-9]{1,5}$/.test(before.slice(host.length + 1))) return true;
  }
  return false;
}

// True when `value` is a URL holding nothing but a scheme, a host and a port.
function originOnly(value) {
  if (!URL_VALUE.test(value) || value.includes('@')) return false;
  try {
    const u = new URL(value);
    return (u.pathname === '' || u.pathname === '/') && u.search === '' && u.hash === '';
  } catch {
    return false;
  }
}

// envFacts(root) → { facts, values }. `facts` is what a scan emits: { files: [{ file, keys }],
// hosts, remote_data_hosts, skipped, evidence }. `values` is every form (secretForms) of every
// value that has SECRET_MIN_LENGTH or more characters and is not an emitted host — for redaction
// only, never written anywhere (a form that is only an origin or a local host name is left out).
// A link is a candidate too, so that it is counted as skipped
// (smallFile never follows one) rather than passed over in silence.
export function envFacts(root) {
  const candidates = [];
  const fileOrLink = (entry) => entry.isFile() || entry.isSymbolicLink();
  for (const entry of names(root)) {
    if (fileOrLink(entry) && ENV_FILE.test(entry.name)) candidates.push({ rel: entry.name, kind: 'env' });
    if (entry.isDirectory() && !SKIP_DIRS.includes(entry.name)) {
      for (const sub of names(path.join(root, entry.name))) {
        if (fileOrLink(sub) && ENV_FILE.test(sub.name)) candidates.push({ rel: path.join(entry.name, sub.name), kind: 'env' });
        if (entry.name === CONFIG_DIR && fileOrLink(sub) && sub.name.endsWith('.json')) candidates.push({ rel: path.join(entry.name, sub.name), kind: 'json' });
      }
    }
  }
  candidates.sort((a, b) => (a.rel < b.rel ? -1 : a.rel > b.rel ? 1 : 0));

  const files = [];
  const hosts = [];
  const remoteDataHosts = [];
  const values = new Set();
  // A form that is only an origin (scheme, host, port) or a local host name is no secret, and
  // redacting it would cut every URL of the app the scout reports (a sign-in marker's included).
  const keep = (value) => {
    for (const form of secretForms(value)) if (form.length >= SECRET_MIN_LENGTH && !originOnly(form) && !isLocalHost(form)) values.add(form);
  };
  const skippedFiles = [];
  for (const { rel, kind } of candidates) {
    const text = smallFile(path.join(root, rel));
    let entries = null;
    if (text !== null && kind === 'env') entries = envEntries(text);
    if (text !== null && kind === 'json') {
      try {
        const parsed = JSON.parse(text);
        entries = jsonEntries(parsed);
        if (!isPlainObject(parsed)) for (const leaf of leaves(parsed)) keep(leaf); // a file that is an array
      } catch {
        entries = null; // the parse error can quote the file: nothing of it is kept
      }
    }
    if (entries === null) {
      skippedFiles.push(rel);
      continue;
    }
    files.push({ file: rel, keys: entries.map((e) => e.key) });
    const found = hostsOf(entries);
    hosts.push(...found);
    // A data store by the key's name, or by the value's own shape (JDBC_URL, a connection string).
    const dataValued = new Set(entries.filter((e) => typeof e.value === 'string' && dataStoreValue(e.value)).map((e) => e.key));
    for (const { key, host } of found) {
      if (DATA_KEY.test(key) && !isLocalHost(host)) remoteDataHosts.push({ key, host });
      else if (dataValued.has(key) && !isLocalHost(host)) remoteDataHosts.push({ key, host });
    }
    for (const { key, value, extra = [] } of entries) {
      for (const text of extra) keep(text);
      if (typeof value !== 'string') continue;
      if (found.some((h) => h.key === key && onlyHost(value, h.host))) continue;
      keep(value);
    }
  }
  // An emitted host is already in the findings: redacting it would only cut the scout's own lines.
  for (const { host } of hosts) values.delete(host);
  const skipped = skippedFiles.length;
  const skippedNote = skipped
    ? `; not read (a link, over ${MAX_FACT_FILE_BYTES} bytes, or not readable as an env or JSON file), so its values are not known and not redacted: ${skippedFiles.join(', ')}`
    : '';
  let evidence = 'no .env, .env.* or config/*.json file at the repo root or one directory below';
  if (files.length) evidence = `read ${files.map((f) => f.file).join(', ')}: key names and hosts only, no value${skippedNote}`;
  else if (skipped) evidence = `no env or config file was read${skippedNote}`;
  return {
    facts: { files, hosts, remote_data_hosts: remoteDataHosts, skipped, evidence },
    values: [...values],
  };
}

// ---- past runs -----------------------------------------------------------------------------------
// A JSON object file → the object; undefined when the file is absent; null when it is not readable
// as a JSON object.
function jsonObjectFile(file) {
  let raw;
  try {
    raw = readFileSync(file, 'utf8');
  } catch (e) {
    return e && e.code === 'ENOENT' ? undefined : null;
  }
  try {
    const v = JSON.parse(raw);
    return isPlainObject(v) ? v : null;
  } catch {
    return null;
  }
}

// A run folder's { reasons, notPlanned }, or null when the folder is missing or a file in it is
// unreadable. A folder that never ran simply has no verdict reasons.
function runFolder(dir) {
  try {
    if (!lstatSync(dir).isDirectory()) return null;
  } catch {
    return null;
  }
  const verdict = jsonObjectFile(path.join(dir, VERDICT_FILE));
  const plan = jsonObjectFile(path.join(dir, RUN_FILES.plan));
  if (verdict === null || plan === null) return null;
  const criteria = verdict && isPlainObject(verdict.criteria) ? Object.values(verdict.criteria) : [];
  return {
    reasons: criteria.filter(isPlainObject).map((c) => c.reason).filter((r) => typeof r === 'string'),
    notPlanned: plan && Array.isArray(plan.not_planned) ? plan.not_planned.filter(isPlainObject) : [],
  };
}

function freshPlanSuggestion(passed, failed, planSha256) {
  return {
    kind: 'fresh_plan',
    text: `the app probably changed; make a fresh plan (plan ${planSha256.slice(0, 12)} passed, and a later run of the same plan stopped at a step)`,
    run_ids: [passed, ...failed],
  };
}

function staleSignInSuggestion(runIds) {
  return {
    kind: 'stale_sign_in',
    text: `the sign-in check is probably stale (${REASONS.needs_auth} in ${runIds.length} runs); look at auth.signed_in_check`,
    run_ids: runIds,
  };
}

function responseReadSuggestion(runIds) {
  return {
    kind: 'response_read',
    text: `use a response read (\`wait_response\`): ${runIds.length} runs left a criterion as ${REASONS.side_effect_not_observable} although an HTTP status was named`,
    run_ids: runIds,
  };
}

// pastRunFacts(root) → { runs_read, skipped, unparsable, suggestions, evidence }. Read-only: it
// opens runs.jsonl, verdict.json and plan.json and writes nothing. Only a run id of the run-folder
// form is ever turned into a path.
export function pastRunFacts(root) {
  let log;
  try {
    log = readRunsLog(root);
  } catch (e) {
    return { runs_read: 0, skipped: 0, unparsable: 0, suggestions: [], evidence: `runs.jsonl could not be read (${e && e.code ? e.code : 'read failed'})` };
  }
  const idForm = new RegExp(RUN_ID_PATTERN);
  const ids = [...new Set(log.entries.map((e) => e.run_id).filter((id) => typeof id === 'string' && idForm.test(id)))];
  const runs = new Map();
  let skipped = 0;
  for (const id of ids) {
    const run = runFolder(path.join(runsRoot(root), id));
    if (run === null) skipped += 1;
    else runs.set(id, run);
  }
  const having = (test) => ids.filter((id) => runs.has(id) && test(runs.get(id)));

  const suggestions = [];
  // (a) a plan that passed, then stopped at a step in a later run of the same plan_sha256
  const passedBy = new Map();
  const failedBy = new Map();
  for (const e of log.entries) {
    if (e.event !== RUN_EVENT || typeof e.plan_sha256 !== 'string' || !runs.has(e.run_id)) continue;
    if (passedBy.has(e.plan_sha256) && runs.get(e.run_id).reasons.includes(REASONS.step_failed)) {
      failedBy.set(e.plan_sha256, [...(failedBy.get(e.plan_sha256) || []), e.run_id]);
    } else if (!passedBy.has(e.plan_sha256) && e.verdict === VERDICTS.PASS) {
      passedBy.set(e.plan_sha256, e.run_id);
    }
  }
  for (const [planSha256, failed] of failedBy) {
    suggestions.push(freshPlanSuggestion(passedBy.get(planSha256), failed, planSha256));
  }
  // (b) needs_auth, repeated
  const needsAuth = having((run) => run.reasons.includes(REASONS.needs_auth));
  if (needsAuth.length >= REPEAT_MIN) suggestions.push(staleSignInSuggestion(needsAuth));
  // (c) side_effect_not_observable with a detail naming an HTTP status code, repeated
  const statusNamed = having((run) => run.notPlanned.some((np) => np.reason === REASONS.side_effect_not_observable && typeof np.detail === 'string' && STATUS_CODE.test(np.detail)));
  if (statusNamed.length >= REPEAT_MIN) {
    suggestions.push(responseReadSuggestion(statusNamed));
  }
  const evidence = ids.length
    ? `.selvedge/runs.jsonl names ${ids.length} run(s): ${runs.size} read, ${skipped} skipped (folder missing or unreadable)`
    : 'no past runs (.selvedge/runs.jsonl names none)';
  return { runs_read: runs.size, skipped, unparsable: log.unparsable, suggestions, evidence };
}
