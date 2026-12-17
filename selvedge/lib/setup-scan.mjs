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
//                 (runner/proxy.mjs) under a read_only config that lists only that origin. An origin
//                 that is remote and not confirmed gets NO request. An existing ready.url is tried
//                 first (one GET); then a local origin gets probeHealthPaths, and a confirmed remote
//                 one the same HEALTH_PATHS through a proxy that allows it (probeHealthPaths builds a
//                 local-only proxy, whose refusal would read as "no health path answers").
//   envFacts      `.env` and `.env.*` at the repo root and one directory below (never under
//                 node_modules or .git) and top-level `config/*.json`: KEY NAMES only, plus a host
//                 for a key whose name ends in one of HOST_SUFFIXES — for a URL value only
//                 `new URL(value).hostname` (never userinfo, path or query), for a bare value only
//                 its leading host characters; anything else is left out. A non-local host under a
//                 key naming a data store (DATA_KEY) is the reason setup proposes "read_only": true.
//                 The values themselves are returned beside the facts, in memory only, so
//                 `setup propose` can redact them from the scout's report; they are never part of
//                 the facts. No parse error text is kept either (it can quote the file).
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
export const HOST_SUFFIXES = Object.freeze(['HOST', 'HOSTNAME', 'URL', 'URI', 'ENDPOINT', 'SERVER', 'ADDR', 'ADDRESS']);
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

// One GET of the origin's root, then the ready URL. Returns { app, ready }; sends nothing to an
// origin that is absent, or remote and not confirmed.
async function reach({ origin, existingReady, session, confirmedRemote, proxyOptions }) {
  if (origin === null) {
    return {
      app: { answers: null, evidence: 'no origin was found, so no request was sent' },
      ready: { url: null, status: null, evidence: 'not checked: no origin' },
    };
  }
  if (!isLocalOrigin(origin) && !confirmedRemote(session, origin)) return remoteNotChecked(origin);
  const remote = !isLocalOrigin(origin);
  const proxy = await startProxy({ config: { origins: [origin], allow_remote: remote, allow_remote_mutation: false, read_only: true }, ...proxyOptions });
  try {
    const get = (url) => getThroughProxy(url, { proxyPort: proxy.port, ca: proxyOptions.ca, timeoutMs: PROBE_TIMEOUT_MS });
    const root = await get(`${origin}/`);
    if (root.blocked) {
      return {
        app: { answers: false, evidence: `the guard refused ${origin} (${root.blocked}), so the app was not reached` },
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
      if (r.status === existingReady.status && !r.blocked) {
        return { app, ready: { url: existingReady.url, status: r.status, evidence: `the existing ready.url answered ${r.status}` } };
      }
      before = `the existing ready.url ${existingReady.url} ${r.status === null ? 'did not answer' : `answered ${r.status}`}; `;
    }
    if (!remote) {
      const found = await probeHealthPaths({ origin });
      if (found !== null) return { app, ready: { url: found.url, status: found.status, evidence: `${before}GET ${found.url} answered ${found.status}` } };
    } else {
      for (const p of HEALTH_PATHS) {
        const r = await get(`${origin}${p}`);
        if (answered2xx(r)) return { app, ready: { url: `${origin}${p}`, status: r.status, evidence: `${before}GET ${origin}${p} answered ${r.status}` } };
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
  const { app, ready } = await reach({ origin, existingReady, session, confirmedRemote, proxyOptions });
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

// `KEY=value` lines (an optional `export`, quotes dropped, a trailing ` # comment` dropped).
function envEntries(text) {
  const entries = [];
  for (const line of text.split(/\r?\n/)) {
    const m = line.match(/^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.-]*)\s*=\s*(.*)$/);
    if (!m) continue;
    let value = m[2].trim();
    const quoted = value.match(/^(['"])(.*)\1$/);
    if (quoted) value = quoted[2];
    else value = value.replace(/\s+#.*$/, '');
    entries.push({ key: m[1], value });
  }
  return entries;
}

// Every string leaf of a JSON object as { key: 'a.b', value } (arrays are not walked).
function jsonEntries(value, prefix = '', depth = 0) {
  if (!isPlainObject(value) || depth > 6) return [];
  const entries = [];
  for (const [k, v] of Object.entries(value)) {
    const key = prefix === '' ? k : `${prefix}.${k}`;
    if (typeof v === 'string') entries.push({ key, value: v });
    else if (isPlainObject(v)) entries.push(...jsonEntries(v, key, depth + 1));
    else entries.push({ key, value: null });
  }
  return entries;
}

const URL_VALUE = /^[a-z][a-z0-9+.-]*:\/\//i;

// The leading host characters of a bare value (a name, an IPv4 or an IPv6 address, up to a port or
// a path), or null when it does not start like a host.
function leadingHost(value) {
  const bracketed = value.match(/^\[[0-9a-f:.]+\]/i);
  if (bracketed) return bracketed[0];
  if (/^[0-9a-f]*(?::[0-9a-f]*){2,}$/i.test(value)) return value; // a bare IPv6 address
  const m = value.match(/^[A-Za-z0-9](?:[A-Za-z0-9.-]{0,252}[A-Za-z0-9])?(?=$|[:/])/);
  return m ? m[0] : null;
}

// The host each host-named key gives: { key, host } (the value itself is never kept).
function hostsOf(entries) {
  const hosts = [];
  for (const { key, value } of entries) {
    if (typeof value !== 'string' || value === '' || !HOST_KEY.test(key)) continue;
    if (URL_VALUE.test(value)) {
      try {
        hosts.push({ key, host: new URL(value).hostname });
      } catch {
        // not a URL after all: left out
      }
    } else {
      const bare = leadingHost(value);
      if (bare !== null) hosts.push({ key, host: bare });
    }
  }
  return hosts.filter((h) => h.host !== '');
}

// True when `value` is nothing but a scheme, `host` and a port: it then says no more than the host.
function onlyHost(value, host) {
  const rest = value.replace(URL_VALUE, '');
  for (const tail of ['', '/']) {
    const before = tail === '' ? rest : rest.endsWith(tail) ? rest.slice(0, -tail.length) : null;
    if (before === host) return true;
    if (before !== null && before.startsWith(`${host}:`) && /^[0-9]{1,5}$/.test(before.slice(host.length + 1))) return true;
  }
  return false;
}

// envFacts(root) → { facts, values }. `facts` is what a scan emits: { files: [{ file, keys }],
// hosts, remote_data_hosts, skipped, evidence }. `values` is every value of SECRET_MIN_LENGTH or
// more characters that is not an emitted host — for redaction only, never written anywhere.
export function envFacts(root) {
  const candidates = [];
  for (const entry of names(root)) {
    if (entry.isFile() && ENV_FILE.test(entry.name)) candidates.push({ rel: entry.name, kind: 'env' });
    if (entry.isDirectory() && !SKIP_DIRS.includes(entry.name)) {
      for (const sub of names(path.join(root, entry.name))) {
        if (sub.isFile() && ENV_FILE.test(sub.name)) candidates.push({ rel: path.join(entry.name, sub.name), kind: 'env' });
        if (entry.name === CONFIG_DIR && sub.isFile() && sub.name.endsWith('.json')) candidates.push({ rel: path.join(entry.name, sub.name), kind: 'json' });
      }
    }
  }
  candidates.sort((a, b) => (a.rel < b.rel ? -1 : a.rel > b.rel ? 1 : 0));

  const files = [];
  const hosts = [];
  const remoteDataHosts = [];
  const values = new Set();
  let skipped = 0;
  for (const { rel, kind } of candidates) {
    const text = smallFile(path.join(root, rel));
    let entries = null;
    if (text !== null && kind === 'env') entries = envEntries(text);
    if (text !== null && kind === 'json') {
      try {
        entries = jsonEntries(JSON.parse(text));
      } catch {
        entries = null; // the parse error can quote the file: nothing of it is kept
      }
    }
    if (entries === null) {
      skipped += 1;
      continue;
    }
    files.push({ file: rel, keys: entries.map((e) => e.key) });
    const found = hostsOf(entries);
    hosts.push(...found);
    for (const { key, host } of found) {
      if (DATA_KEY.test(key) && !isLocalHost(host)) remoteDataHosts.push({ key, host });
    }
    for (const { key, value } of entries) {
      if (typeof value !== 'string' || value.length < SECRET_MIN_LENGTH) continue;
      if (found.some((h) => h.key === key && onlyHost(value, h.host))) continue;
      values.add(value);
    }
  }
  const evidence = files.length
    ? `read ${files.map((f) => f.file).join(', ')}: key names and hosts only, no value`
    : 'no .env, .env.* or config/*.json file at the repo root or one directory below';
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
