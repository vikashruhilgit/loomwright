// read-only-driver.mjs — drives selvedge.json `read_only` through both guard layers and the criterion
// executor, for test-route-guard.sh. Not named test-*, so selvedge/tests/run.sh never runs it directly.
//
//   node read-only-driver.mjs <lib dir> <log dir> nobrowser   → the route layer's decision table and
//                                                              the config normalization (no Chromium)
//   node read-only-driver.mjs <lib dir> <log dir> browser     → real-Chromium arms; imports Playwright
//                                                              from $PW_MODULE (tests/lib/playwright-cache.sh)
// Prints one JSON object { <scenario>: result, … }. Each browser scenario starts its own recording
// app server (the `app` below for click pages; servers.mjs for the 307 form) and its own guarded
// browser, closed before the next starts. A scenario that throws reports { error } instead.
//
// `routeLayer: false` is openGuardedContext's TEST-ONLY switch: that scenario proves the proxy alone
// refuses a localhost write under read_only.
import http from 'node:http';
import { mkdirSync } from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { startServers } from './servers.mjs';

const [libDir, logRoot, mode] = process.argv.slice(2);
const G = await import(pathToFileURL(path.join(libDir, 'runner', 'route-guard.mjs')).href);
const E = await import(pathToFileURL(path.join(libDir, 'env-config.mjs')).href);

const results = {};
const watchdog = setTimeout(() => {
  process.stdout.write(`${JSON.stringify({ ...results, watchdog: 'read-only-driver timed out' })}\n`);
  process.exit(3);
}, 180000);
const errText = (e) => String(e && e.message ? e.message : e).split('\n')[0];

if (mode === 'nobrowser') {
  const ro = { origins: ['http://localhost:4001', 'https://shop.example.com'], allow_remote: true, allow_remote_mutation: true, read_only: true };
  const plain = { origins: ['http://localhost:4001'] };
  const d = (cfg, url, method = 'GET') => {
    const r = G.checkRequest(cfg, url, method);
    return r.allow ? 'allow' : `${r.reason} ${r.host}`;
  };
  results.check_request = {
    local_post: d(ro, 'http://localhost:4001/save', 'POST'),
    local_put: d(ro, 'http://localhost:4001/save', 'PUT'),
    local_patch: d(ro, 'http://localhost:4001/save', 'PATCH'),
    local_delete: d(ro, 'http://localhost:4001/save', 'DELETE'),
    local_propfind: d(ro, 'http://localhost:4001/save', 'PROPFIND'),
    local_get: d(ro, 'http://localhost:4001/x'),
    local_head: d(ro, 'http://localhost:4001/x', 'HEAD'),
    local_options: d(ro, 'http://localhost:4001/x', 'OPTIONS'),
    remote_post: d(ro, 'https://shop.example.com/cart', 'POST'),
    unlisted_post: d(ro, 'http://localhost:4002/save', 'POST'),
    absent_local_post: d(plain, 'http://localhost:4001/save', 'POST'),
    false_local_post: d({ ...plain, read_only: false }, 'http://localhost:4001/save', 'POST'),
  };
  const v = (cfg) => {
    try {
      return E.validateConfig(cfg).read_only;
    } catch (e) {
      return `${e.reason}`;
    }
  };
  results.normalized = {
    absent: v({ schema_version: 1, origins: ['http://localhost:4001'] }),
    on: v({ schema_version: 1, origins: ['http://localhost:4001'], read_only: true }),
    off: v({ schema_version: 1, origins: ['http://localhost:4001'], read_only: false }),
    not_boolean: v({ schema_version: 1, origins: ['http://localhost:4001'], read_only: 'yes' }),
  };
  clearTimeout(watchdog);
  process.stdout.write(`${JSON.stringify(results)}\n`);
  process.exit(0);
}

if (mode !== 'browser') {
  process.stderr.write(`usage: read-only-driver.mjs <lib dir> <log dir> nobrowser|browser (got ${mode})\n`);
  process.exit(2);
}

const X = await import(pathToFileURL(path.join(libDir, 'runner', 'execute.mjs')).href);
const { chromium } = await import(pathToFileURL(process.env.PW_MODULE).href);

// The app: click pages, recording every request it receives (method and path).
//   /click-form  a form whose Save button submits a POST to /save
//   /late        a "Save later" button whose click starts a fetch POST to /save-late after 200 ms
//   anything else  200 text naming the method and path
async function startApp() {
  const events = [];
  const sockets = new Set();
  const server = http.createServer((req, res) => {
    events.push({ method: req.method, path: req.url });
    req.resume();
    const page = (body) => {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
      res.end(`<!doctype html><html><head><meta charset="utf-8"><title>app</title></head><body>${body}</body></html>`);
    };
    if (req.url === '/click-form') {
      page('<form method="POST" action="/save"><input name="k" value="v"><button type="submit">Save</button></form>');
      return;
    }
    if (req.url === '/late') {
      page('<p id="s">idle</p><button type="button" onclick="setTimeout(() => { fetch(\'/save-late\', { method: \'POST\', body: \'k=v\' }).catch(() => {}); }, 200)">Save later</button>');
      return;
    }
    res.writeHead(200, { 'content-type': 'text/plain; charset=utf-8' });
    res.end(`app ${req.method} ${req.url}\n`);
  });
  server.on('connection', (s) => {
    sockets.add(s);
    s.once('close', () => sockets.delete(s));
  });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;
  return {
    origin: `http://localhost:${port}`,
    events,
    close: () => new Promise((resolve) => {
      server.close(() => resolve());
      for (const s of sockets) s.destroy();
    }),
  };
}

let n = 0;
// executeCriterion, as `selvedge run` calls it, under a read_only config.
const execute = async (name, { config = (app) => ({ origins: [app.origin], read_only: true }), steps }) => {
  n += 1;
  const runDir = path.join(logRoot, `${n}-${name}`);
  mkdirSync(runDir, { recursive: true });
  const app = await startApp();
  const lines = [];
  try {
    const s = steps(app);
    const end = await X.executeCriterion({
      id: `c-00000000000${n}`, steps: s, resolved: s, chromium, config: config(app), runDir, stepTimeoutMs: 5000, write: (l) => lines.push(l),
    });
    results[name] = { id: `c-00000000000${n}`, end, lines, app: app.events, port: new URL(app.origin).port };
  } catch (e) {
    results[name] = { error: String(e && e.stack ? e.stack : e) };
  } finally {
    await app.close();
  }
};

// AC1: a `request` POST to localhost is BLOCKED read_only_mutation_refused at the request step.
await execute('ro_request', {
  steps: (app) => [
    { type: 'goto', url: `${app.origin}/` },
    { type: 'request', method: 'POST', url: `${app.origin}/api/save`, json: { k: 'v' } },
    { type: 'read', property: 'response_status' },
    { type: 'expect', op: 'equals', value: 200 },
  ],
});

// AC1: a click-submitted form POST ends the criterion at the click; the goto after it never runs.
await execute('ro_click', {
  steps: (app) => [
    { type: 'goto', url: `${app.origin}/click-form` },
    { type: 'click', locator: { role: 'button', name: 'Save' } },
    { type: 'goto', url: `${app.origin}/after` },
  ],
});

// AC1 late case: the click is the last step and its POST starts 200 ms later; the post-loop quiet
// wait sees it, so the criterion is BLOCKED at that click, never COMPLETED.
await execute('ro_late', {
  steps: (app) => [
    { type: 'goto', url: `${app.origin}/late` },
    { type: 'click', locator: { role: 'button', name: 'Save later' } },
  ],
});

// AC3 (control): the same click-form criterion without read_only completes and the POST lands.
await execute('rw_click', {
  config: (app) => ({ origins: [app.origin] }),
  steps: (app) => [
    { type: 'goto', url: `${app.origin}/click-form` },
    { type: 'click', locator: { role: 'button', name: 'Save' } },
  ],
});

// A guarded context on servers.mjs fixtures (its /form307 page auto-submits a POST to /r307).
const guarded = async (name, { routeLayer = true }, body) => {
  n += 1;
  const dir = path.join(logRoot, `${n}-${name}`);
  mkdirSync(dir, { recursive: true });
  const servers = await startServers(['A'], dir);
  let guard = null;
  try {
    guard = await G.openGuardedContext({ chromium, config: { origins: [servers.A.origin], read_only: true }, routeLayer });
    await body(guard, servers);
    results[name] = { blocks: guard.blocks, proxyBlocks: guard.proxy.blocks, A: servers.A.events, port: servers.A.port };
  } catch (e) {
    results[name] = { error: String(e && e.stack ? e.stack : e) };
  } finally {
    if (guard) await guard.close();
    await servers.closeAll();
  }
};

// Poll until `pred` holds or `ms` passes.
const until = async (pred, ms = 5000) => {
  const end = Date.now() + ms;
  while (Date.now() < end && !pred()) await new Promise((r) => setTimeout(r, 25));
};

// AC1 proxy only (routeLayer: false): the localhost form POST is refused by the proxy; A records no POST.
await guarded('ro_route_off', { routeLayer: false }, async (guard, { A }) => {
  await guard.page.goto(`${A.origin}/form307?to=${encodeURIComponent(`${A.origin}/landing`)}`).catch((e) => errText(e));
  await until(() => guard.blocks.some((b) => b.reason === E.REASONS.read_only_mutation_refused));
});

// AC2: a form POST the app would answer 307: the first hop is already refused by the route layer, so
// A records zero POST requests (and no hop is ever sent).
await guarded('ro_307', {}, async (guard, { A }) => {
  await guard.page.goto(`${A.origin}/form307?to=${encodeURIComponent(`${A.origin}/landing`)}`).catch((e) => errText(e));
  await until(() => guard.blocks.some((b) => b.reason === E.REASONS.read_only_mutation_refused));
});

clearTimeout(watchdog);
process.stdout.write(`${JSON.stringify(results)}\n`);
