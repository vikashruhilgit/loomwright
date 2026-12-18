#!/usr/bin/env bash
# test-run.sh — pins `selvedge run` (selvedge/lib/runner/run.mjs), the one step executor
# (runner/steps.mjs), one criterion in a fresh guarded context (runner/execute.mjs: stable wait,
# stuck screen, screenshot) and the evidence writer (runner/evidence.mjs: appendEvidence). Every arm
# turns red under its row of the brief's pin-mutation table.
#
# Two parts:
#   1. no-browser arms (always run): SELVEDGE_PLAYWRIGHT_MODULE is tests/fixtures/stub-playwright.mjs,
#      whose chromium.launch appends `launch` to $STUB_PW_LOG and returns a fake browser, so "no
#      browser launched" is read from that marker file: AC9, AC10, AC17, AC18, AC19, AC20, and the
#      config_base arms (a plan frozen with --base runs with that ref's selvedge.json and hooks; a
#      legacy folder, an unreadable recorded ref and `run --base` as an assertion).
#   2. real-Chromium arms against the fixture app (tests/fixtures/app-server.mjs) with Playwright from
#      tests/lib/playwright-cache.sh: AC11–AC17, AC21. Under CI an install failure is a hard FAIL
#      (playwright_install_failed); outside CI it is a SKIP and part 1 decides.
#
# Plans are hand-written (the generator in tests/lib/run-helpers.sh) and frozen with `selvedge plan --init` + `--freeze`
# (no planner), except AC21's, which tests/fixtures/stub-planner.sh mode `modal` writes. Every run
# gets a recording SELVEDGE_PLANNER and a PATH-stub `claude`; AC17 asserts neither was ever called.
# Hermetic: a fresh temp HOME (PLAYWRIGHT_BROWSERS_PATH is exported by the helper BEFORE HOME moves),
# temp git repos as target projects, no model and no network beyond the helper's pinned install.
# One fixture app process for the whole file, stopped on exit. Needs node (>= 18) and git.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$TESTS_DIR/.." && pwd)"
CLI="$PLUGIN_DIR/bin/selvedge"
LIB="$PLUGIN_DIR/lib"
APP="$TESTS_DIR/fixtures/app-server.mjs"
export STUB_PW="$TESTS_DIR/fixtures/stub-playwright.mjs"
export SELVEDGE_LIB="$LIB"

pass=0; fail=0
ok() { pass=$((pass + 1)); echo "  ok   $1"; }
ko() { fail=$((fail + 1)); echo "  FAIL $1"; }
finish() { echo "test-run: $pass passed, $fail failed"; [ "$fail" -eq 0 ]; exit $?; }

for tool in node git; do
  command -v "$tool" >/dev/null 2>&1 || { echo "  FAIL $tool is not on PATH (test-run.sh needs it)"; echo "test-run: 0 passed, 1 failed"; exit 1; }
done

# shellcheck source=lib/playwright-cache.sh
. "$TESTS_DIR/lib/playwright-cache.sh"   # exports PLAYWRIGHT_BROWSERS_PATH while HOME is still real

TMP="$(mktemp -d "${TMPDIR:-/tmp}/selvedge-run.XXXXXX")" || exit 1
SRV_PID=""
cleanup() {
  if [ -n "$SRV_PID" ]; then
    kill "$SRV_PID" 2>/dev/null
    wait "$SRV_PID" 2>/dev/null
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT
REAL_HOME="$HOME"
export HOME="$TMP/home"
export GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$TMP/o"
# Every variable an arm asserts the unset path of starts unset; arms that set one pass it explicitly.
unset SELVEDGE_PLANNER SELVEDGE_PLAYWRIGHT_MODULE SELVEDGE_ENTRY SELVEDGE_RUN_BUDGET_MS \
  SELVEDGE_PLANNER_TOKEN_BUDGET SELVEDGE_STEP_TIMEOUT_MS SELVEDGE_RUN_DIR SELVEDGE_BASE NODE_PATH \
  PLAYWRIGHT_DISABLE_FORCED_CHROMIUM_PROXIED_LOOPBACK STUB_PW_GOTO_MS STUB_PW_TEXT STUB_PLANNER_MODE \
  STUB_PLANNER_LOG SHOP_USER SHOP_BLANK SHOP_UNSET WR_PASS

# shellcheck source=lib/run-helpers.sh
. "$TESTS_DIR/lib/run-helpers.sh"   # the fixture app, newrepo, folder, stub_spec, the planner shims
rh_start_app
rh_setup
R="$TMP/repo"; newrepo "$R"
export STUB_PW_LOG="$TMP/launches.log"

# run <label> <run-dir> [<env args>…] — `selvedge run $RUN_ARGS <run-dir>` in $R (or $RUN_CWD) with
# the recording planner shims and `env <env args>`; sets OUT / ERR (files), RC and DIR; empties the
# launch log first. RUN_ARGS holds extra `run` flags (e.g. `--base main`).
run() {
  local label="$1" dir="$2"; shift 2
  OUT="$TMP/o/$label.out"; ERR="$TMP/o/$label.err"
  : > "$STUB_PW_LOG"
  # shellcheck disable=SC2086  # RUN_ARGS is split into its words on purpose
  (cd "${RUN_CWD:-$R}" && env "SELVEDGE_PLANNER=sh $TMP/planner-shim.sh" "PATH=$TMP/stubbin:$PATH" "$@" bash "$CLI" run ${RUN_ARGS:-} "$dir" >"$OUT" 2>"$ERR"); RC=$?
  DIR="$dir"
  export OUT ERR RC DIR
}

# check <label> <js expression> — evaluated over the last run(), with:
#   out err rc    the call's stdout, stderr and exit code
#   ev            the run folder's evidence.jsonl lines, parsed ([] when absent)
#   vj ids vc(i)  verdict.json (null when absent), plan.json's criterion ids, criterion i's entry
#   has(n) f(n)   <DIR>/<n> exists / its text (null when absent)
#   txt(p) jl(p)  any file's text (or "") / its JSON lines
#   launches()    `launch` lines in the stub's marker file for this run
#   hashes(d)     {file: sha256} of every file under folder d
check() {
  local label="$1" expr="$2" got
  got="$(node -e '
const fs = require("fs");
const path = require("path");
const crypto = require("crypto");
const E = process.env;
const txt = (p) => { try { return fs.readFileSync(p, "utf8"); } catch { return ""; } };
const jl = (p) => txt(p).split("\n").filter((l) => l.trim() !== "").map((l) => JSON.parse(l));
const out = txt(E.OUT), err = txt(E.ERR), rc = Number(E.RC);
const f = (n) => { try { return fs.readFileSync(path.join(E.DIR, n), "utf8"); } catch { return null; } };
const has = (n) => fs.existsSync(path.join(E.DIR, n));
const ev = jl(path.join(E.DIR, "evidence.jsonl"));
const vj = f("verdict.json") === null ? null : JSON.parse(f("verdict.json"));
const ids = Object.keys(JSON.parse(f("plan.json") || "{\"steps_by_criterion\":{}}").steps_by_criterion);
const vc = (i) => vj.criteria[ids[i]];
const launches = () => txt(E.STUB_PW_LOG).split("\n").filter((l) => l === "launch").length;
const walk = (d) => fs.readdirSync(d).sort().flatMap((n) => { const p = path.join(d, n); return fs.statSync(p).isDirectory() ? walk(p) : [p]; });
const hashes = (d) => Object.fromEntries(walk(d).map((p) => [p, crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex")]));
let v;
try { v = eval(process.argv[1]); } catch (e) { v = "error: " + e.message; }
if (v === true) process.stdout.write("true");
else process.stdout.write("false (" + String(v).slice(0, 80) + ") rc=" + E.RC + " out=" + JSON.stringify(out.slice(0, 500)) + " err=" + JSON.stringify(err.slice(-900)) + " verdict=" + JSON.stringify(vj && vj.criteria).slice(0, 600));
' "$expr" 2>&1)"
  if [ "$got" = "true" ]; then ok "$label"; else ko "$label — $got"; fi
}

STUB="SELVEDGE_PLAYWRIGHT_MODULE=$STUB_PW"

echo "-- static: one executor, no Playwright import, no string-literal reason, guarded main()"
reasons="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
console.log(Object.keys(E.REASONS).join('|'));")"
hits="$(cd "$LIB/runner" && grep -nE "['\"\`]($reasons)['\"\`]" run.mjs steps.mjs execute.mjs evidence.mjs action-responses.mjs)"
{ [ -n "$reasons" ] && [ -z "$hits" ]; } && ok "AC1 runner/run.mjs, steps.mjs, execute.mjs, evidence.mjs and action-responses.mjs name no reason as a string literal (REASONS only)" || ko "string-literal reasons: $hits"
n="$(grep -cE "(from|import\() *['\"]playwright" "$LIB/runner/run.mjs" "$LIB/runner/steps.mjs" "$LIB/runner/execute.mjs" "$LIB/runner/action-responses.mjs" | awk -F: '{s += $2} END {print s + 0}')"
[ "$n" = "0" ] && ok "the runner modules never import playwright by name (resolved at run time)" || ko "runner modules import playwright ($n hits)"
{ grep -qE "import \{[^}]*runStep[^}]*\} from './runner/steps.mjs'" "$LIB/snapshot.mjs" \
  && ! grep -qE "^(async )?function (locate|navigate|runStep)\b" "$LIB/snapshot.mjs" \
  && grep -qE "import \{[^}]*runStep[^}]*\} from './steps.mjs'" "$LIB/runner/execute.mjs" \
  && grep -qE "import \{[^}]*openGuardedContext[^}]*\} from './route-guard.mjs'" "$LIB/runner/execute.mjs" \
  && grep -qE "import \{[^}]*deriveVerdict[^}]*\} from '../verdict.mjs'" "$LIB/runner/run.mjs"; } \
  && ok "one executor: snapshot.mjs and execute.mjs import runStep from runner/steps.mjs (snapshot.mjs defines none); execute.mjs opens the one guard; run.mjs derives the verdict through deriveVerdict" \
  || ko "a second executor, guard or verdict path"
{ grep -qE "import \{[^}]*isMain[^}]*\} from '../env-config.mjs'" "$LIB/runner/run.mjs" && grep -qF "if (isMain(import.meta.url))" "$LIB/runner/run.mjs"; } \
  && ok "run.mjs guards main() with the one isMain from env-config.mjs" || ko "run.mjs main() is unguarded or isMain is copied"

echo "-- wait_response: the recorder's helpers, the reply reads and the evidence record (no browser)"
wr="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/action-responses.mjs').href);
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/steps.mjs').href);
const set = A.setCookieSummaries(['sid=VAL-9z; Path=/; HttpOnly; SameSite=lax', 'pref=VAL-8y; Secure; SameSite=Bogus; Max-Age=60', 'sid=VAL-7x; HttpOnly; Secure; SameSite=Strict', '=VAL-6w']);
const read = (property, state) => S.readValue(null, { type: 'read', property }, state).then((v) => v, (e) => 'throws');
const caught = { reply: { status: 401, text: '', headers: {}, truncated: false, set_cookie: set, body: 'empty' } };
const out = {
  set: JSON.stringify(set) === JSON.stringify({ sid: 'set; HttpOnly; Secure; SameSite=Strict', pref: 'set; Secure' }) && !JSON.stringify(set).includes('VAL-'),
  match: A.urlPatternMatches('http://h:1/api/*', 'http://h:1/api/login?x=1') && !A.urlPatternMatches('http://h:1/api/*', 'http://h:1/api/a/b')
    && A.urlPatternMatches('http://h:1/api/login?q=1', 'http://h:1/api/login') && !A.urlPatternMatches('http://h:1/api/login', 'http://h:2/api/login'),
  body: ['', 'x'.repeat(S.RESPONSE_TEXT_CAP + 1), '{\"a\":1}', 'ok'].map(A.bodyClass).join() === 'empty,truncated,json,not_json',
  hidden: JSON.stringify(A.HIDDEN_REPLY_HEADERS) === JSON.stringify(['set-cookie', 'cookie', 'authorization']),
  missed: (await read('response_status', { reply: null, replyMissed: true })) === null && (await read('response_set_cookie:sid', { reply: null, replyMissed: true })) === null,
  nosource: (await read('response_status', { reply: null })) === 'throws',
  cookie: (await read('response_set_cookie:sid', { reply: caught.reply })) === 'set; HttpOnly; Secure; SameSite=Strict' && (await read('response_set_cookie:other', { reply: caught.reply })) === 'not set'
    && (await read('response_set_cookie:sid', { reply: { status: 200, text: '', headers: {} } })) === null,
};
const bad = Object.entries(out).filter(([, v]) => v !== true).map(([k]) => k);
process.stdout.write(bad.length ? 'bad ' + bad.join(',') : 'yes');" 2>&1)"
pick="$(node --input-type=module -e "
import { EventEmitter } from 'node:events';
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/action-responses.mjs').href);
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/steps.mjs').href);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
// a stub page: request(url) starts a request now, answer(req, status, ms) answers it after ms
const stub = () => {
  const page = new EventEmitter();
  const request = (url, method = 'POST') => { const r = { url: () => url, method: () => method }; page.emit('request', r); return r; };
  const answer = (r, status, ms) => setTimeout(() => page.emit('response', { request: () => r, status: () => status, allHeaders: async () => ({ 'content-type': 'application/json' }), headers: () => ({}), headerValues: async () => [], text: async () => '{}' }), ms);
  const fail = (r, ms) => setTimeout(() => page.emit('requestfailed', r), ms);
  return { page, request, answer, fail };
};
const O = 'http://h:1';
const out = {};
{ // the first-started match answers after the step timeout, a later one at once: nothing is read
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const slow = s.request(O + '/api/login'); s.answer(slow, 401, 600);
  const fast = s.request(O + '/api/telemetry'); s.answer(fast, 200, 5);
  const w = await rec.wait({ method: 'POST', url: O + '/api/*', after: 0, timeoutMs: 250 });
  out.noFallback = w.reply === null && w.path === null && w.matched === 1;
}
{ // same exact URL, first slow past the timeout: the second's reply is not read either
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.answer(a, 401, 600);
  const b = s.request(O + '/api/login'); s.answer(b, 200, 5);
  const w = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 250 });
  out.sameUrl = w.reply === null && w.matched === 1;
}
{ // AC9: both answer in time, the later-started first: the first-started one is read, matched 2
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.answer(a, 401, 120);
  const b = s.request(O + '/api/telemetry'); s.answer(b, 200, 5);
  const w = await rec.wait({ method: 'POST', url: O + '/api/*', after: 0, timeoutMs: 1000 });
  out.firstByStart = w.reply !== null && w.reply.status === 401 && w.path === '/api/login' && w.matched === 2;
}
{ // AC7: a response that came before the wait started is caught
  const s = stub(); const rec = A.armActionResponses(s.page, { watch: [{ method: 'POST', url: O + '/api/login' }] }); rec.mark(0);
  const a = s.request(O + '/api/login'); s.answer(a, 200, 1); await sleep(30);
  const w = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 0 });
  out.early = w.reply !== null && w.reply.status === 200 && w.matched === 1;
}
{ // a first-started match that failed (network error) is no candidate: the next by start order is read
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.fail(a, 5);
  const b = s.request(O + '/api/login'); s.answer(b, 200, 40);
  const w = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 1000 });
  out.failedSkipped = w.reply !== null && w.reply.status === 200 && w.matched === 1;
}
{ // AC8: nothing matching: no reply, matched 0; a request before the action is not counted
  const s = stub(); const rec = A.armActionResponses(s.page);
  const pre = s.request(O + '/api/login'); s.answer(pre, 200, 1); rec.mark(0);
  const w = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 100 });
  out.none = w.reply === null && w.matched === 0;
}
{ // a refused match with no reply read is the guard's answer (BLOCKED), not a missed reply
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.fail(a, 1);
  const blocks = [{ url: O + '/api/login', reason: S.GUARD_REASONS[0], layer: 'route' }];
  out.refused = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 100, blocks }).then(() => false, (e) => e instanceof S.GuardRefusal);
}
{ // a refused match with no other candidate is reported at once, never only at the step's deadline
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.fail(a, 1);
  const blocks = [{ url: O + '/api/login', reason: S.GUARD_REASONS[0], layer: 'route' }];
  const t0 = Date.now();
  const thrown = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 5000, blocks }).then(() => false, (e) => e instanceof S.GuardRefusal);
  out.refusedFast = thrown && Date.now() - t0 < 1000;
}
{ // ... but while a later match that did not fail is still pending, it is waited on and read
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.fail(a, 1);
  const b = s.request(O + '/api/login'); s.answer(b, 200, 150);
  const blocks = [{ url: O + '/api/login', reason: S.GUARD_REASONS[0], layer: 'route' }];
  const w = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 1000, blocks }).catch(() => null);
  out.liveWaited = w !== null && w.reply !== null && w.reply.status === 200;
}
{ // a refusal on a redirect hop names the hop's url; redirectedFrom (first hop) or requestUrl (any hop) is the request's;
  // both are reported at once at the production timeout, never only at the step's deadline
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login'); s.fail(a, 1);
  const blocks = [{ url: 'http://remote:2/next', redirectedFrom: O + '/api/login', reason: S.GUARD_REASONS[1], layer: 'route' }];
  let t0 = Date.now();
  out.refusedHop = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 5000, blocks }).then(() => false, (e) => e instanceof S.GuardRefusal && e.reason === S.GUARD_REASONS[1])
    && Date.now() - t0 < 1000;
  const s2 = stub(); const rec2 = A.armActionResponses(s2.page); rec2.mark(0);
  const c = s2.request(O + '/api/login'); s2.fail(c, 1);
  const blocks2 = [{ url: 'http://remote:2/third', redirectedFrom: O + '/hop1', requestUrl: O + '/api/login', reason: S.GUARD_REASONS[1], layer: 'route' }];
  t0 = Date.now();
  out.refusedDeepHop = await rec2.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 5000, blocks: blocks2 }).then(() => false, (e) => e instanceof S.GuardRefusal)
    && Date.now() - t0 < 1000;
}
{ // a response the guard's proxy answered (403 + X-Selvedge-Blocked with a guard reason) is GuardRefusal
  const s = stub(); const rec = A.armActionResponses(s.page); rec.mark(0);
  const a = s.request(O + '/api/login');
  setTimeout(() => s.page.emit('response', { request: () => a, status: () => 403, allHeaders: async () => ({ 'X-Selvedge-Blocked': S.GUARD_REASONS[0] }), headers: () => ({}), headerValues: async () => [], text: async () => '' }), 5);
  out.proxyRefused = await rec.wait({ method: 'POST', url: O + '/api/login', after: 0, timeoutMs: 1000 }).then(() => false, (e) => e instanceof S.GuardRefusal && e.reason === S.GUARD_REASONS[0]);
}
const bad = Object.entries(out).filter(([, v]) => v !== true).map(([k]) => k);
process.stdout.write(bad.length ? 'bad ' + bad.join(',') : 'yes');" 2>&1)"
[ "$pick" = "yes" ] && ok "wait_response recorder: the first non-failed match by request start order is read or nothing is (a later match that answered is never read in place of a first one still pending at the timeout; matched still counts it), an early response is caught, a failed first match is skipped, no match reads null with matched 0, a refused match is GuardRefusal (at once when no live match is left, while a live later match is still waited on and read; a refusal on a redirect hop by redirectedFrom or requestUrl; a proxy 403 with X-Selvedge-Blocked)" || ko "wait_response recorder selection: $pick"
[ "$wr" = "yes" ] && ok "wait_response helpers: Set-Cookie summarised as set + HttpOnly/Secure/SameSite (last header wins, never the value), * within one path segment, query ignored, body json/not_json/empty/truncated; a missed wait_response reads null, no reply source throws, response_set_cookie reads not set / null for a request reply" || ko "wait_response helpers: $wr"
ev="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/evidence.mjs').href);
const base = { kind: 'step', criterion: 'c-000000000001', step: 3, type: 'wait_response', locator: null, outcome: 'ok', value: null, duration_ms: 5 };
const rec = { method: 'POST', url: 'http://h:1/api/*', path: '/api/login', status: 401, matched: 2, body: 'json' };
const none = { method: 'POST', url: 'http://h:1/api/login', path: null, status: null, matched: 0, body: null };
const P = (l) => E.evidenceLineProblem(l);
const w = E.stepLine({ criterion: 'c-000000000001', index: 3, step: { type: 'wait_response', method: 'POST', url: 'http://h:1/api/login?token=tq-55#frag' }, outcome: 'ok', durationMs: 1, caught: { reply: { status: 200, body: 'not_json' }, matched: 1, path: '/api/login' } });
const wn = E.stepLine({ criterion: 'c-000000000001', index: 3, step: { type: 'wait_response', method: 'GET', url: 'http://h:1/x' }, outcome: 'ok', durationMs: 1, caught: { reply: null, matched: 0, path: null } });
const out = {
  ok: P({ ...base, response: rec }) === null && P({ ...base, response: none }) === null,
  extra: P({ ...base, response: { ...rec, text: 'x' } }) !== null,
  missing: P(base) !== null && P({ ...base, response: { ...rec, body: undefined } }) !== null,
  elsewhere: P({ ...base, type: 'read', response: rec }) !== null,
  values: P({ ...base, response: { ...rec, body: 'html' } }) !== null && P({ ...base, response: { ...rec, body: null } }) !== null && P({ ...base, response: { ...rec, matched: -1 } }) !== null,
  writer: P(w) === null && w.response.url === 'http://h:1/api/login' && !JSON.stringify(w).includes('tq-55') && w.response.status === 200 && w.response.body === 'not_json' && w.response.matched === 1
    && P(wn) === null && wn.response.status === null && wn.response.matched === 0,
};
const bad = Object.entries(out).filter(([, v]) => v !== true).map(([k]) => k);
process.stdout.write(bad.length ? 'bad ' + bad.join(',') : 'yes');" 2>&1)"
[ "$ev" = "yes" ] && ok "the evidence reader refuses a wait_response record with an extra or a missing key, a bad body class, or on another step type; the writer's record (query left out) and a nothing-matched record pass it" || ko "wait_response evidence record: $ev"

echo "-- CLI surface and usage"
out="$(bash "$CLI" 2>&1)"
grep -qE '^ +run <run-dir> ' <<<"$out" && ok "the CLI help lists run" || ko "help: '$out'"
DIR="$TMP/none"; run help help
check "selvedge run help exits 0 and documents SELVEDGE_ENTRY, SELVEDGE_RUN_BUDGET_MS and the exit codes" 'rc === 0 && ["SELVEDGE_ENTRY", "SELVEDGE_RUN_BUDGET_MS", "SELVEDGE_STEP_TIMEOUT_MS", "already_run", "plan_modified"].every((s) => out.includes(s))'
run nodir "$TMP/no-such-dir" "$STUB"
check "a <run-dir> that is not a directory: exit 2 (usage); nothing launched" 'rc === 2 && err.includes("is not a directory") && launches() === 0'

echo "-- AC9 plan_modified / not_frozen before anything launches"
F9="$(folder ac9 "$R" "$(stub_spec 9)")"
[ -n "$F9" ] && ok "setup: a frozen folder" || ko "setup: folder ac9: $(cat "$TMP/o/freeze-ac9.err" 2>/dev/null)"
node -e 'const fs = require("fs"); const f = process.argv[1]; const b = fs.readFileSync(f); const i = b.indexOf("stub"); b[i] = "S".charCodeAt(0); fs.writeFileSync(f, b);' "$F9/plan.json"
run ac9 "$F9" "$STUB"
check "AC9 one byte of plan.json edited: exit 2 plan_modified on stderr, no evidence.jsonl, no verdict.json, no browser launched" \
  'rc === 2 && err.includes("plan_modified") && !has("evidence.jsonl") && !has("verdict.json") && launches() === 0'
F9b="$(cd "$R" && bash "$CLI" plan --init "$TMP/crit-ac9.json" 2>/dev/null)"
cp "$F9/plan.json" "$F9b/plan.json"
run ac9-nofreeze "$F9b" "$STUB"
check "AC9 a folder with no plan.sha256: exit 2 not_frozen, no evidence.jsonl, no browser launched" \
  'rc === 2 && err.includes("not_frozen") && !has("evidence.jsonl") && launches() === 0'
# the header's order: a missing freeze.json is not_frozen even when plan.json was edited too
mv "$F9/freeze.json" "$TMP/f9-freeze.json"
run ac9-order "$F9" "$STUB"
check "AC9 no freeze.json AND an edited plan.json: exit 2 not_frozen, never plan_modified (not_frozen comes first), no evidence.jsonl, no launch" \
  'rc === 2 && err.includes("not_frozen") && err.includes("freeze.json") && !err.includes("plan_modified") && !has("evidence.jsonl") && launches() === 0'
mv "$TMP/f9-freeze.json" "$F9/freeze.json"
F9c="$(folder ac9-both "$R" "$(stub_spec 40)")"
node -e 'const fs = require("fs"), c = require("crypto"); const d = process.argv[1]; const f = d + "/plan.json"; const b = fs.readFileSync(f); const i = b.indexOf("stub"); b[i] = "S".charCodeAt(0); fs.writeFileSync(f, b); fs.writeFileSync(d + "/plan.sha256", c.createHash("sha256").update(b).digest("hex") + "  plan.json\n");' "$F9c"
run ac9-both "$F9c" "$STUB"
check "AC9 a first run: plan.json and plan.sha256 edited together still exit 2 plan_modified (the folder's freeze line in runs.jsonl disagrees), no evidence.jsonl, no browser launched" \
  'rc === 2 && err.includes("plan_modified") && err.includes("freeze line") && !has("evidence.jsonl") && !has("run.claim") && launches() === 0'

echo "-- AC10, AC18, AC17 a run, a second run of the same folder, the runs.jsonl line (stub browser)"
R18="$TMP/repo18"; newrepo "$R18"; export R18
F18="$(folder ac18 "$R18" "$(stub_spec 1 2)")"
RUN_CWD="$R18" run ac18 "$F18" "$STUB"
check "a stub-browser run of two criteria: exit 0, both PASS, one launch per criterion (a fresh context each)" \
  'rc === 0 && vc(0).verdict === "PASS" && vc(1).verdict === "PASS" && launches() === 2 && out.includes("verdict PASS")'
check "AC18 runs.jsonl gains one event:\"run\" line for the run, with every field; entry session by default" \
  'const ls = jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "run"); const l = ls[0]; const keys = ["event", "ts", "run_id", "entry", "counts", "verdict", "planner_tokens", "duration_ms", "plan_sha256", "criteria_sha256", "plan_revision", "replay_of"]; ls.length === 1 && JSON.stringify(Object.keys(l)) === JSON.stringify(keys) && l.run_id === path.basename(E.DIR) && l.entry === "session" && l.verdict === "PASS" && l.counts.PASS === 2 && l.counts.FAIL === 0 && l.plan_revision === 1 && l.replay_of === null && l.plan_sha256 === vj.plan_sha256 && l.criteria_sha256 === JSON.parse(f("plan.json")).criteria_sha256 && Number.isInteger(l.duration_ms)'
check "AC5 a plan frozen without --base records config_base null in freeze.json and its freeze line, and its run prints no config-source line (the working tree is read as before)" \
  'const fl = jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "freeze" && l.run_id === path.basename(E.DIR)); const z = JSON.parse(f("freeze.json")); "config_base" in z && z.config_base === null && fl.length === 1 && "config_base" in fl[0] && fl[0].config_base === null && !err.includes("records no config source") && !err.includes("config source")'
node -e 'const fs = require("fs"), path = require("path"), crypto = require("crypto"); const walk = (d) => fs.readdirSync(d).sort().flatMap((n) => { const p = path.join(d, n); return fs.statSync(p).isDirectory() ? walk(p) : [p]; }); fs.writeFileSync(process.argv[2], JSON.stringify(Object.fromEntries(walk(process.argv[1]).map((p) => [p, crypto.createHash("sha256").update(fs.readFileSync(p)).digest("hex")]))));' "$F18" "$TMP/f18-hashes.json"
export F18_HASHES="$TMP/f18-hashes.json"
RUN_CWD="$R18" run ac10 "$F18" "$STUB"
check "AC10 the same folder again: exit 2 already_run, no browser launched, no file in the folder changes, no run line added" \
  'rc === 2 && err.includes("already_run") && launches() === 0 && JSON.stringify(hashes(E.DIR)) === txt(E.F18_HASHES) && jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "run").length === 1'
(cd "$R18" && bash "$CLI" verdict "$F18" >/dev/null 2>&1)
check "AC18 re-running selvedge verdict on the folder adds no runs.jsonl line" 'jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "run").length === 1'
F18b="$(folder ac18b "$R18" "$(stub_spec 3)")"
RUN_CWD="$R18" run ac18-ci "$F18b" "$STUB" SELVEDGE_ENTRY=ci
check "AC18 a second run with SELVEDGE_ENTRY=ci: exactly one more run line, entry ci" \
  'const ls = jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "run"); rc === 0 && ls.length === 2 && ls[1].entry === "ci" && ls[1].run_id === path.basename(E.DIR)'
F18c="$(folder ac18c "$R18" "$(stub_spec 4)")"
RUN_CWD="$R18" run ac18-bad "$F18c" "$STUB" SELVEDGE_ENTRY=nightly
check "AC18 SELVEDGE_ENTRY=nightly: a usage error (exit 2) naming SELVEDGE_ENTRY; no evidence, no launch, no run line" \
  'rc === 2 && err.includes("SELVEDGE_ENTRY") && !has("evidence.jsonl") && launches() === 0 && jl(E.R18 + "/.selvedge/runs.jsonl").filter((l) => l.event === "run").length === 2'

echo "-- AC19 budgets (stub browser)"
F19="$(folder ac19 "$R" "$(stub_spec 5 6 7)")"
run ac19 "$F19" "$STUB" STUB_PW_GOTO_MS=700 SELVEDGE_RUN_BUDGET_MS=300
check "AC19 SELVEDGE_RUN_BUDGET_MS spent by the first criterion: it PASSes, the other two are BLOCKED budget_exceeded and get no browser (one launch)" \
  'rc === 2 && vc(0).verdict === "PASS" && vc(1).verdict === "BLOCKED" && vc(1).reason === "budget_exceeded" && vc(2).reason === "budget_exceeded" && launches() === 1 && ev.filter((l) => l.kind === "step" && l.criterion !== ids[0]).length === 0'
F19b="$(folder ac19b "$R" "$(SPEC_EXTRA=',"usage":{"input_tokens":111,"output_tokens":22}' stub_spec 8 9)")"
run ac19b "$F19b" "$STUB" SELVEDGE_PLANNER_TOKEN_BUDGET=100
check "AC19 freeze.json planner tokens 133 > SELVEDGE_PLANNER_TOKEN_BUDGET=100: every criterion BLOCKED budget_exceeded, no browser launched, exit 2" \
  'rc === 2 && JSON.parse(f("freeze.json")).planner_tokens.input_tokens === 111 && ids.every((id) => vj.criteria[id].verdict === "BLOCKED" && vj.criteria[id].reason === "budget_exceeded") && launches() === 0'

echo "-- AC20 hooks and data_state (stub browser)"
F20="$(folder ac20 "$R" "$(SPEC_EXTRA=',"plan_time_actions":2' stub_spec 10)")"
run ac20 "$F20" "$STUB"
check "AC20 no seed/reset hook: data_state unmanaged, hooks_run [], plan_time_actions 2 = freeze.json's" \
  'rc === 0 && vj.data_state === "unmanaged" && JSON.stringify(vj.hooks_run) === "[]" && JSON.parse(f("freeze.json")).plan_time_actions === 2 && vj.plan_time_actions === 2'
RH="$TMP/repo-hook"; newrepo "$RH"
printf '{"schema_version":1,"origins":["%s"],"hooks":{"reset":"echo reset >> \\"$STUB_PW_LOG\\""}}\n' "$AURL" > "$RH/selvedge.json"
(cd "$RH" && node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-approvals.mjs').href);
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
const { config, root } = E.loadConfig();
A.writeApproval({ root, identity: A.repoIdentity(root), sha256: A.hooksSha256(config.hooks) });") \
  && ok "setup: the reset hook is approved for its repo" || ko "setup: approval not written"
F20b="$(folder ac20b "$RH" "$(stub_spec 11)")"
RUN_CWD="$RH" run ac20-hook "$F20b" "$STUB"
check "AC20 an approved reset hook runs before the first browser launch; data_state managed, hooks_run [\"reset\"], no plan_time_actions" \
  'rc === 0 && txt(E.STUB_PW_LOG) === "reset\nlaunch\n" && vj.data_state === "managed" && JSON.stringify(vj.hooks_run) === "[\"reset\"]" && !("plan_time_actions" in vj)'
RUN_CWD="$RH" run ac10-hook "$F20b" "$STUB"
check "AC10 a folder that already ran, in a repo with an approved reset hook: already_run is refused before the hook runs or a browser launches" \
  'rc === 2 && err.includes("already_run") && txt(E.STUB_PW_LOG) === "" && !has("run.claim")'
F20h="$(folder ac20h "$RH" "$(stub_spec 41)")"
: > "$F20h/run.claim"
RUN_CWD="$RH" run claim-held "$F20h" "$STUB"
check "a folder another run has claimed (run.claim): exit 2 already_run before the hook runs or a browser launches; the other run's claim is left alone" \
  'rc === 2 && err.includes("already_run") && err.includes("run.claim") && txt(E.STUB_PW_LOG) === "" && !has("evidence.jsonl") && has("run.claim")'
RS="$TMP/repo-slow-hook"; newrepo "$RS"
printf '{"schema_version":1,"origins":["%s"],"hooks":{"reset":"sleep 1; echo reset >> \\"$STUB_PW_LOG\\""}}\n' "$AURL" > "$RS/selvedge.json"
(cd "$RS" && node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-approvals.mjs').href);
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
const { config, root } = E.loadConfig();
A.writeApproval({ root, identity: A.repoIdentity(root), sha256: A.hooksSha256(config.hooks) });")
FR="$(folder race "$RS" "$(stub_spec 42)")"
: > "$STUB_PW_LOG"
race_pids=""
for n in 1 2; do
  (cd "$RS" && env "SELVEDGE_PLANNER=sh $TMP/planner-shim.sh" "PATH=$TMP/stubbin:$PATH" "$STUB" bash "$CLI" run "$FR" >"$TMP/o/race$n.out" 2>"$TMP/o/race$n.err"; echo $? > "$TMP/o/race$n.rc") &
  race_pids="$race_pids $!"
done
# shellcheck disable=SC2086  # the two pids, split on purpose; a bare `wait` would also wait on the fixture app
wait $race_pids
OUT="$TMP/o/race1.out"; ERR="$TMP/o/race2.err"; RC=0; DIR="$FR"; export OUT ERR RC DIR TMP
check "two runs started together on one folder with a slow approved reset hook: the hook runs once, one run exits 0 and the other 2 already_run, no run.claim left" \
  'const rcs = [1, 2].map((n) => Number(txt(E.TMP + "/o/race" + n + ".rc").trim())).sort(); const errs = txt(E.TMP + "/o/race1.err") + txt(E.TMP + "/o/race2.err"); txt(E.STUB_PW_LOG).split("\n").filter((l) => l === "reset").length === 1 && JSON.stringify(rcs) === "[0,2]" && errs.includes("already_run") && has("evidence.jsonl") && !has("run.claim")'
RU="$TMP/repo-unapproved"; newrepo "$RU"
printf '{"schema_version":1,"origins":["%s"],"hooks":{"reset":"echo reset >> \\"$STUB_PW_LOG\\""}}\n' "$AURL" > "$RU/selvedge.json"
F20c="$(folder ac20c "$RU" "$(stub_spec 12 13)")"
RUN_CWD="$RU" run ac20-unapproved "$F20c" "$STUB"
check "AC20 a reset hook not approved: every criterion BLOCKED env_hooks_unapproved, the hook did not run, no browser launched" \
  'rc === 2 && ids.every((id) => vj.criteria[id].reason === "env_hooks_unapproved") && txt(E.STUB_PW_LOG) === "" && JSON.stringify(vj.hooks_run) === "[]"'
check "AC20 a working-tree plan: the relayed approve hint is the bare \`selvedge env approve\` (no --base, no --base-name)" \
  'err.includes("hook reset: selvedge env: env_hooks_unapproved: ") && err.includes("run `selvedge env approve` in a terminal") && !err.includes("approve --base") && !err.includes("--base-name")'
check "AC10 ready absent: no poll, no ready stderr line (the runs above)" '!err.includes("ready") && !err.includes("target_not_ready")'

echo "-- read_only hooks and the ready check (stub browser)"
RRO="$TMP/repo-ro-hook"; newrepo "$RRO"
printf '{"schema_version":1,"origins":["%s"],"read_only":true,"hooks":{"reset":"echo reset >> \\"$STUB_PW_LOG\\""}}\n' "$AURL" > "$RRO/selvedge.json"
(cd "$RRO" && node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-approvals.mjs').href);
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
const { config, root } = E.loadConfig();
A.writeApproval({ root, identity: A.repoIdentity(root), sha256: A.hooksSha256(config.hooks) });")
Fro="$(folder ro-hook "$RRO" "$(stub_spec 43 44)")"
RUN_CWD="$RRO" run ro-hook "$Fro" "$STUB"
check "AC5 read_only with an approved reset hook: every criterion BLOCKED env_hooks_read_only (relayed from env hook), the hook did not run, nothing launched" \
  'rc === 2 && ids.every((id) => vj.criteria[id].verdict === "BLOCKED" && vj.criteria[id].reason === "env_hooks_read_only") && txt(E.STUB_PW_LOG) === "" && JSON.stringify(vj.hooks_run) === "[]" && has("evidence.jsonl")'
# A port nothing listens on (bound, then released).
DOWN_PORT="$(node -e 'const s = require("net").createServer(); s.listen(0, "127.0.0.1", () => { const p = s.address().port; s.close(() => console.log(p)); });')"
RDN="$TMP/repo-not-ready"; newrepo "$RDN"
printf '{"schema_version":1,"origins":["%s","http://localhost:%s"],"ready":{"url":"http://localhost:%s/health/ready","timeout_s":1},"comment":{"redact":["nothing-[0-9]+"]}}\n' "$AURL" "$DOWN_PORT" "$DOWN_PORT" > "$RDN/selvedge.json"
Fdn="$(folder not-ready "$RDN" "$(stub_spec 45 46)")"
export DOWN_PORT
RUN_CWD="$RDN" run not-ready "$Fdn" "$STUB"
check "down app: every criterion BLOCKED target_not_ready, launches() === 0, evidence and verdict.json written, stderr names the last status (no answer)" \
  'rc === 2 && ids.every((id) => vj.criteria[id].verdict === "BLOCKED" && vj.criteria[id].reason === "target_not_ready") && launches() === 0 && has("evidence.jsonl") && has("verdict.json") && err.includes("target_not_ready: http://localhost:" + E.DOWN_PORT + "/health/ready did not answer 200 within 1s") && err.includes("last: no answer") && out.includes("BLOCKED target_not_ready")'
RRD="$TMP/repo-ready"; newrepo "$RRD"
printf '{"schema_version":1,"origins":["%s"],"ready":{"url":"%s/","status":200,"timeout_s":2}}\n' "$AURL" "$AURL" > "$RRD/selvedge.json"
Frd="$(folder ready "$RRD" "$(stub_spec 47)")"
RUN_CWD="$RRD" run ready "$Frd" "$STUB"
check "a ready app (fixture server answering 200): the run goes on and launches" \
  'rc === 0 && vc(0).verdict === "PASS" && launches() === 1 && err.includes("ready: " + E.AURL + "/ answered 200") && !err.includes("target_not_ready")'

echo "-- changed_from compares the previous read of the same locator and property"
cf="$(node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const S = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/runner/steps.mjs').href);
const count = { type: 'read', property: 'text', locator: { testid: 'count' } };
const other = { type: 'read', property: 'text', locator: { testid: 'other' } };
const no = { op: 'changed_from', value: false }, yes = { op: 'changed_from', value: true };
const r = (st, v) => S.readEntry(st, v);
const out = [
  S.expectMatches(no, [r(count, '0'), r(other, '1'), r(count, '1')]) === false,
  S.expectMatches(yes, [r(count, '0'), r(other, '1'), r(count, '1')]) === true,
  S.expectMatches(no, [r(count, '0'), r(other, '7'), r(count, '0')]) === true,
  S.expectMatches(no, [r(other, '1'), r(count, '1')]) === false,
  S.expectMatches(no, [r({ type: 'read', property: 'text', locator: { role: 'button', name: 'A' } }, '1'), r({ type: 'read', property: 'text', locator: { name: 'A', role: 'button' } }, '1')]) === true,
  S.expectMatches(no, [r({ type: 'read', property: 'value', locator: { testid: 'count' } }, '1'), r(count, '1')]) === false,
];
process.stdout.write(out.join(','));")"
[ "$cf" = "true,true,true,true,true,true" ] \
  && ok "expectMatches changed_from: baseline 0, an unrelated read 1, counter 1 is changed (false does not match); no earlier read of that locator+property never matches; key order of a locator does not matter" \
  || ko "changed_from over reads: $cf"
FCF="$(folder changed-from "$R" '{"criteria":[{"text":"Opening page two leaves the url unchanged","polarity":"negative","steps":[{"type":"goto","url":"$O/"},{"type":"read","property":"url"},{"type":"read","property":"text","locator":{"testid":"x"}},{"type":"goto","url":"$O/two"},{"type":"read","property":"url"},{"type":"expect","op":"changed_from","value":false}]}]}')"
[ -n "$FCF" ] && ok "setup: a frozen changed_from folder" || ko "setup: folder changed-from: $(cat "$TMP/o/freeze-changed-from.err" 2>/dev/null)"
run changed-from "$FCF" "$STUB" "STUB_PW_TEXT=$AURL/two"
check "a run whose url changes (/ → /two) with an unrelated read equal to the new url in between: changed_from false is mismatched, FAIL (never PASS)" \
  'const x = ev.find((l) => l.type === "expect"); rc === 1 && vc(0).verdict === "FAIL" && x.outcome === "mismatched" && vc(0).read_value === E.AURL + "/two"'

echo "-- per-criterion and pre-launch refusals (stub browser)"
RB="$TMP/repo-branches"; newrepo "$RB"
printf '{"schema_version":1,"origins":["%s","http://localhost:1"]}\n' "$AURL" > "$RB/selvedge.json"
FB="$(folder branches "$RB" '{"origins":["$O","http://localhost:1"],"criteria":[
{"text":"Port one reads \"stub\"","steps":[{"type":"goto","url":"http://localhost:1/"},{"type":"read","property":"text","locator":{"testid":"x"}},{"type":"expect","op":"equals","value":"stub"}]},
{"text":"An unset user reads \"stub\"","steps":[{"type":"goto","url":"$O/echo"},{"type":"fill","locator":{"label":"User"},"value":"{{SHOP_UNSET}}"},{"type":"read","property":"text","locator":{"testid":"x"}},{"type":"expect","op":"equals","value":"stub"}]},
{"text":"The audit log records \"sent\"","not_planned":{"reason":"side_effect_not_observable","detail":"no page shows the audit log"}},
{"text":"Criterion B4 reads \"stub\"","steps":[{"type":"goto","url":"$O/"},{"type":"read","property":"text","locator":{"testid":"x"}},{"type":"expect","op":"equals","value":"stub"}]}]}')"
printf '{"schema_version":1,"origins":["%s"]}\n' "$AURL" > "$RB/selvedge.json"
RUN_CWD="$RB" run branches "$FB" "$STUB"
check "a goto origin selvedge.json no longer allows: that criterion BLOCKED host_not_allowed, before any browser" \
  'rc === 2 && vc(0).verdict === "BLOCKED" && vc(0).reason === "host_not_allowed" && !ev.some((l) => l.kind === "step" && l.criterion === ids[0])'
check "an unset {{NAME}}: that criterion BLOCKED placeholder_unset, the name on stderr; the other criteria still run (one launch)" \
  'vc(1).reason === "placeholder_unset" && err.includes("SHOP_UNSET") && vc(2).verdict === "PASS" && launches() === 1'
check "a not_planned criterion: a criterion_end not_planned line with the plan reason; NOT_VERIFIABLE side_effect_not_observable" \
  'const np = JSON.parse(f("plan.json")).not_planned[0].id; const e = ev.find((l) => l.kind === "criterion_end" && l.criterion === np); e.outcome === "not_planned" && e.reason === "side_effect_not_observable" && vj.criteria[np].verdict === "NOT_VERIFIABLE" && vj.criteria[np].reason === "side_effect_not_observable"'
FP="$(folder nopw "$R" "$(stub_spec 14)")"
run nopw "$FP" "SELVEDGE_PLAYWRIGHT_MODULE=$TMP/no-such-playwright.mjs"
check "Playwright that does not resolve: every criterion BLOCKED playwright_unavailable; run_start playwright_version null" \
  'rc === 2 && vc(0).reason === "playwright_unavailable" && ev[0].playwright_version === null'
RF="$TMP/repo-failing-hook"; newrepo "$RF"
printf '{"schema_version":1,"origins":["%s"],"hooks":{"reset":"exit 7"}}\n' "$AURL" > "$RF/selvedge.json"
(cd "$RF" && node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const A = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-approvals.mjs').href);
const E = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/env-config.mjs').href);
const { config, root } = E.loadConfig();
A.writeApproval({ root, identity: A.repoIdentity(root), sha256: A.hooksSha256(config.hooks) });")
FF="$(folder failhook "$RF" "$(stub_spec 15)")"
RUN_CWD="$RF" run failhook "$FF" "$STUB"
check "an approved reset hook that fails (exit 7): exit 1, nothing written to the run folder, no browser launched" \
  'rc === 1 && err.includes("hook reset failed") && !has("evidence.jsonl") && !has("verdict.json") && !has("run.claim") && launches() === 0'
run badbudget "$FF" "$STUB" SELVEDGE_RUN_BUDGET_MS=soon
check "SELVEDGE_RUN_BUDGET_MS=soon: a usage error (exit 2) naming it; nothing written" 'rc === 2 && err.includes("SELVEDGE_RUN_BUDGET_MS") && !has("evidence.jsonl") && launches() === 0'
run badtimeout "$FF" "$STUB" SELVEDGE_STEP_TIMEOUT_MS=0
check "SELVEDGE_STEP_TIMEOUT_MS=0: a usage error (exit 2) naming it; nothing written" 'rc === 2 && err.includes("SELVEDGE_STEP_TIMEOUT_MS") && !has("evidence.jsonl")'
rm "$RF/selvedge.json"
RUN_CWD="$RF" run noconfig "$FF" "$STUB"
check "no selvedge.json: exit 2 config_absent; nothing written, no browser launched" 'rc === 2 && err.includes("config_absent") && !has("evidence.jsonl") && launches() === 0'

echo "-- config_base: run reads selvedge.json from the source the plan was frozen against (stub browser)"
# A second local origin X the plan visits (nothing listens on port 1: host_not_allowed and the hooks
# are decided before any browser). WT_HOOK is the hook at freeze time, kept by the working tree;
# MAIN_HOOK is the one a later main commit brings.
XURL="http://localhost:1"; export XURL
WT_HOOK='"hooks":{"reset":"echo wt-reset >> \"$STUB_PW_LOG\""}'
MAIN_HOOK='"hooks":{"reset":"echo main-reset >> \"$STUB_PW_LOG\""}'
SPEC_X='{"origins":["$O","'"$XURL"'"],"criteria":['"${STUB_C/TEXT/Criterion 60}"',{"text":"Criterion X reads \"stub\"","steps":[{"type":"goto","url":"'"$XURL"'/"},{"type":"read","property":"text","locator":{"testid":"x"}},{"type":"expect","op":"equals","value":"stub"}]}]}'
# runlines <repo> — the number of event:"run" lines in <repo>'s runs.jsonl
runlines() { grep -c '"event":"run"' "$1/.selvedge/runs.jsonl" 2>/dev/null || true; }

RCB="$TMP/repo-cfgbase"; newrepo "$RCB"; git -C "$RCB" symbolic-ref HEAD refs/heads/main; export RCB
cfg "$RCB" "[\"$AURL\",\"$XURL\"]" "$WT_HOOK"
gitc "$RCB" add selvedge.json && gitc "$RCB" commit -q -m base
FCB="$(FREEZE_BASE=main folder cfgbase "$RCB" "$SPEC_X")"
[ -n "$FCB" ] && ok "setup: a plan visiting origins A and X frozen with --base main (main allows both)" || ko "setup: folder cfgbase: $(cat "$TMP/o/freeze-cfgbase.err" 2>/dev/null)"
FCBP="$(cd "$RCB" && env "SELVEDGE_PLANNER=bash $TESTS_DIR/fixtures/stub-planner.sh" STUB_PLANNER_MODE=valid bash "$CLI" plan "$TMP/crit-cfgbase.json" --base main 2>"$TMP/o/plan-cfgbase.err")"
OUT=/dev/null ERR=/dev/null RC=0 DIR="$FCB"; export OUT ERR RC DIR FCBP
check "AC1 plan --freeze <dir> --base main: freeze.json and the runs.jsonl freeze line both carry config_base \"main\"" \
  'const fl = jl(E.RCB + "/.selvedge/runs.jsonl").filter((l) => l.event === "freeze" && l.run_id === path.basename(E.DIR)); JSON.parse(f("freeze.json")).config_base === "main" && fl.length === 1 && fl[0].config_base === "main"'
check "AC1 the bare plan <criteria.json> --base main (stub planner) records config_base \"main\" the same way" \
  'const fl = jl(E.RCB + "/.selvedge/runs.jsonl").filter((l) => l.event === "freeze" && l.run_id === path.basename(E.FCBP)); E.FCBP !== "" && JSON.parse(txt(E.FCBP + "/freeze.json")).config_base === "main" && fl.length === 1 && fl[0].config_base === "main"'
# main moves on: it drops X and changes the reset hook; the working tree keeps X and the old hook
cfg "$RCB" "[\"$AURL\"]" "$MAIN_HOOK"
gitc "$RCB" commit -qam 'main drops X, new reset hook'
cfg "$RCB" "[\"$AURL\",\"$XURL\"]" "$WT_HOOK"
approve_hooks "$RCB" main
RUN_CWD="$RCB" run cfgbase "$FCB" "$STUB"
check "AC2 a plan frozen with --base main runs with main's selvedge.json: the goto to X (only the working tree allows it) is BLOCKED host_not_allowed, the A criterion PASSes, main's reset hook ran (never the working tree's) before the one launch" \
  'rc === 2 && vc(0).verdict === "PASS" && vc(1).verdict === "BLOCKED" && vc(1).reason === "host_not_allowed" && txt(E.STUB_PW_LOG) === "main-reset\nlaunch\n" && JSON.stringify(vj.hooks_run) === "[\"reset\"]" && err.includes("config source: main (git show main:selvedge.json), recorded at freeze")'

RCN="$TMP/repo-cfgbase-nohook"; newrepo "$RCN"; git -C "$RCN" symbolic-ref HEAD refs/heads/main
cfg "$RCN" "[\"$AURL\",\"$XURL\"]"
gitc "$RCN" add selvedge.json && gitc "$RCN" commit -q -m base
FCN="$(FREEZE_BASE=main folder cfgbase-nohook "$RCN" "$SPEC_X")"
cfg "$RCN" "[\"$AURL\"]"; gitc "$RCN" commit -qam 'main drops X'
cfg "$RCN" "[\"$AURL\",\"$XURL\"]"
RUN_CWD="$RCN" run cfgbase-nohook "$FCN" "$STUB"
check "AC2 hook-free: main drops X after the freeze while the working tree keeps it: X is BLOCKED host_not_allowed (no browser for it), A PASSes with one launch" \
  'rc === 2 && vc(0).verdict === "PASS" && vc(1).reason === "host_not_allowed" && launches() === 1 && !ev.some((l) => l.kind === "step" && l.criterion === ids[1])'

FCB4="$(FREEZE_BASE=main folder cfgbase-ac4 "$RCB" "$(stub_spec 61)")"
approve_hooks "$RCB"   # only the working tree's hooks approved now (one hooks hash per repo)
RUN_CWD="$RCB" run cfgbase-ac4 "$FCB4" "$STUB"
check "AC4 a base-frozen plan with only the working-tree hooks approved: every criterion BLOCKED env_hooks_unapproved, no hook ran, nothing launched (the hook is checked as env hook reset --base main)" \
  'rc === 2 && ids.every((id) => vj.criteria[id].verdict === "BLOCKED" && vj.criteria[id].reason === "env_hooks_unapproved") && txt(E.STUB_PW_LOG) === "" && JSON.stringify(vj.hooks_run) === "[]"'
check "AC4 the relayed approve hint names the config it checked: \`selvedge env approve --base main\`, never the bare command (which would approve the working tree's hooks)" \
  'err.includes("run `selvedge env approve --base main` in a terminal") && !err.includes("run `selvedge env approve` in a terminal")'

for edit in change delete; do
  Fe="$(FREEZE_BASE=main folder "cfgbase-$edit" "$RCB" "$(stub_spec 62)")"
  node -e 'const fs = require("fs"); const f = process.argv[1] + "/freeze.json"; const z = JSON.parse(fs.readFileSync(f, "utf8")); if (process.argv[2] === "change") z.config_base = "pr-head"; else delete z.config_base; fs.writeFileSync(f, JSON.stringify(z, null, 2) + "\n");' "$Fe" "$edit"
  before="$(runlines "$RCB")"; export BEFORE="$before"
  if [ "$edit" = change ]; then export WANT_SRC='"pr-head"'; else export WANT_SRC='nothing (no config_base key)'; fi
  RUN_CWD="$RCB" run "cfgbase-$edit" "$Fe" "$STUB"
  check "AC1 freeze.json config_base edited ($edit): exit 2 plan_modified naming config_base; no evidence, no verdict.json, no run.claim, no hook, no launch, no run line" \
    'rc === 2 && err.includes("plan_modified") && err.includes("config_base") && !has("evidence.jsonl") && !has("verdict.json") && !has("run.claim") && txt(E.STUB_PW_LOG) === "" && jl(E.RCB + "/.selvedge/runs.jsonl").filter((l) => l.event === "run").length === Number(E.BEFORE)'
  check "AC1 the $edit message renders both sources verbatim: freeze.json's as $WANT_SRC, the freeze line's as \"main\"" \
    'err.includes(`freeze.json records config_base ${E.WANT_SRC}, but the freeze line for run ${path.basename(E.DIR)} in `) && err.includes(` records "main": the freeze record was edited; nothing was run`)'
done

# a config_base that is neither a string nor null, edited identically into freeze.json AND its freeze
# line: still refused, and the message names the real problem, never a drift between equal records
Fo="$(FREEZE_BASE=main folder cfgbase-object "$RCB" "$(stub_spec 69)")"
node -e '
const fs = require("fs"), path = require("path");
const [d, root] = process.argv.slice(1); const id = path.basename(d); const bad = { ref: "main" };
const f = d + "/freeze.json"; const z = JSON.parse(fs.readFileSync(f, "utf8")); z.config_base = bad; fs.writeFileSync(f, JSON.stringify(z, null, 2) + "\n");
const log = root + "/.selvedge/runs.jsonl";
fs.writeFileSync(log, fs.readFileSync(log, "utf8").split("\n").map((l) => { if (!l.trim()) return l; const v = JSON.parse(l); if (v.event === "freeze" && v.run_id === id) { v.config_base = bad; return JSON.stringify(v); } return l; }).join("\n"));' "$Fo" "$RCB"
RUN_CWD="$RCB" run cfgbase-object "$Fo" "$STUB"
check "AC1 a non-string config_base ({\"ref\":\"main\"}) edited alike into freeze.json and its freeze line: exit 2 plan_modified naming it as neither a ref string nor null (no self-contradictory drift message); nothing claimed, written or launched" \
  'rc === 2 && err.includes("plan_modified") && err.includes(`freeze.json records config_base {"ref":"main"}, which is neither a ref string nor null`) && !err.includes(", but the freeze line") && !has("evidence.jsonl") && !has("run.claim") && txt(E.STUB_PW_LOG) === ""'

echo "-- config_base: the recorded ref is resolved to a commit ONCE per run (stub browser)"
# main's reset hook moves main to branch moved, whose selvedge.json has another (unapproved) seed hook.
# Read per hook, the seed would come from moved's tip (env_hooks_unapproved); read at the commit the
# run resolved at its start, it is main's own seed, which runs.
RMV="$TMP/repo-cfgbase-moves"; newrepo "$RMV"; git -C "$RMV" symbolic-ref HEAD refs/heads/main; export RMV
cfg "$RMV" "[\"$AURL\"]" '"hooks":{"reset":"git update-ref refs/heads/main refs/heads/moved","seed":"echo old-seed >> \"$STUB_PW_LOG\""}'
gitc "$RMV" add selvedge.json && gitc "$RMV" commit -q -m base
MAIN_AT_START="$(git -C "$RMV" rev-parse main)"; export MAIN_AT_START
gitc "$RMV" checkout -q -b moved
cfg "$RMV" "[\"$AURL\"]" '"hooks":{"reset":"git update-ref refs/heads/main refs/heads/moved","seed":"echo new-seed >> \"$STUB_PW_LOG\""}'
gitc "$RMV" commit -qam 'moved: another seed hook' && gitc "$RMV" checkout -q main
MOVED_AT="$(git -C "$RMV" rev-parse moved)"; export MOVED_AT
approve_hooks "$RMV" main   # main's hooks only; moved's seed is not approved
FMV="$(FREEZE_BASE=main folder cfgbase-moves "$RMV" "$(stub_spec 70)")"
RUN_CWD="$RMV" run cfgbase-moves "$FMV" "$STUB"
check "2b main moves mid-run (its reset hook moves it): the seed hook still comes from the commit resolved at the start (old-seed ran, never new-seed), exit 0 PASS, main now at moved" \
  'rc === 0 && vc(0).verdict === "PASS" && txt(E.STUB_PW_LOG) === "old-seed\nlaunch\n" && JSON.stringify(vj.hooks_run) === "[\"reset\",\"seed\"]" && require("child_process").execFileSync("git", ["rev-parse", "main"], { cwd: E.RMV, encoding: "utf8" }).trim() === E.MOVED_AT'
check "2b stderr names the ref and the one commit it was read at; the hooks were read at that commit under the ref name; the records keep the ref name" \
  'err.includes(`config source: main (git show main:selvedge.json), recorded at freeze; read at commit ${E.MAIN_AT_START} for this whole run`) && err.includes(`hook seed: selvedge env: config source: main at ${E.MAIN_AT_START} (git show ${E.MAIN_AT_START}:selvedge.json)`) && JSON.parse(f("freeze.json")).config_base === "main"'

echo "-- config_base: a folder frozen before the key existed (stub browser)"
F6="$(folder legacy "$R" "$(stub_spec 63)")"
strip_config_base "$F6"
run legacy "$F6" "$STUB"
check "AC6 a legacy folder (no config_base in freeze.json or its freeze line): it runs on the working tree (exit 0, PASS) and stderr says once that it records no config source" \
  'rc === 0 && vc(0).verdict === "PASS" && launches() === 1 && err.split("records no config source").length === 2 && !("config_base" in JSON.parse(f("freeze.json")))'
F6b="$(folder legacy-added "$R" "$(stub_spec 64)")"
strip_config_base "$F6b" line-only
run legacy-added "$F6b" "$STUB"
check "AC1 config_base added to a legacy folder's freeze.json (its freeze line has none): exit 2 plan_modified, nothing written, no launch" \
  'rc === 2 && err.includes("plan_modified") && !has("evidence.jsonl") && !has("run.claim") && launches() === 0'
check "AC1 that message renders freeze.json's null as \"null (the working tree)\" and the keyless line as \"nothing (no config_base key)\"" \
  'err.includes("freeze.json records config_base null (the working tree), but the freeze line for run ") && err.includes(" records nothing (no config_base key): the freeze record was edited; nothing was run")'

echo "-- config_base: a recorded base that can no longer be read (stub browser)"
RCU="$TMP/repo-cfgbase-gone"; newrepo "$RCU"; git -C "$RCU" symbolic-ref HEAD refs/heads/main; export RCU
cfg "$RCU" "[\"$AURL\"]" "$WT_HOOK"
gitc "$RCU" add selvedge.json && gitc "$RCU" commit -q -m base
for b in gone nocfg badjson; do gitc "$RCU" branch "$b"; done
approve_hooks "$RCU" main   # the same hooks every branch holds: a readable base would run them
FG="$(FREEZE_BASE=gone folder cfg-gone "$RCU" "$(stub_spec 65)")"
FN="$(FREEZE_BASE=nocfg folder cfg-nocfg "$RCU" "$(stub_spec 66)")"
FJ="$(FREEZE_BASE=badjson folder cfg-badjson "$RCU" "$(stub_spec 67)")"
{ [ -n "$FG" ] && [ -n "$FN" ] && [ -n "$FJ" ]; } && ok "setup: three plans frozen against branches gone, nocfg and badjson" || ko "setup: cfg-gone/nocfg/badjson: $(cat "$TMP/o/freeze-cfg-"*.err 2>/dev/null)"
gitc "$RCU" branch -q -D gone
gitc "$RCU" checkout -q nocfg && gitc "$RCU" rm -q selvedge.json && gitc "$RCU" commit -q -m 'drop selvedge.json' && gitc "$RCU" checkout -q main
gitc "$RCU" checkout -q badjson && printf '{"schema_version":1,' > "$RCU/selvedge.json" && gitc "$RCU" commit -qam 'break selvedge.json' && gitc "$RCU" checkout -q main
for c in "gone|$FG|base_config_unreadable" "nocfg|$FN|base_config_unreadable" "badjson|$FJ|config_invalid_json"; do
  b="${c%%|*}"; rest="${c#*|}"; d="${rest%%|*}"; export WANT="${rest#*|}"
  RUN_CWD="$RCU" run "cfg-$b" "$d" "$STUB"
  check "AC7 the recorded base $b can no longer be read: exit 2 $WANT; no evidence.jsonl, no verdict.json, no run.claim, no hook ran, nothing launched, no run line" \
    'rc === 2 && err.includes(E.WANT) && !has("evidence.jsonl") && !has("verdict.json") && !has("run.claim") && txt(E.STUB_PW_LOG) === "" && jl(E.RCU + "/.selvedge/runs.jsonl").filter((l) => l.event === "run").length === 0'
done
RUN_CWD="$RCU" run cfg-nocfg-msg "$FN" "$STUB"
check "AC7 the nocfg message names the recorded ref (cannot read nocfg:selvedge.json), never the 40-hex commit the run pinned and read" \
  'rc === 2 && err.includes("base_config_unreadable") && err.includes("cannot read nocfg:selvedge.json (") && !/base_config_unreadable[^\n]*[0-9a-f]{40}/.test(err)'

echo "-- config_base: --base on run is an assertion (stub browser)"
approve_hooks "$RCB" main
FCB8="$(FREEZE_BASE=main folder cfgbase-ac8 "$RCB" "$(stub_spec 68)")"
RUN_ARGS="--base pr-head" RUN_CWD="$RCB" run cfgbase-mismatch "$FCB8" "$STUB"
check "AC8 run --base pr-head on a folder recording main: exit 2 base_mismatch; nothing claimed or written, no hook, no launch" \
  'rc === 2 && err.includes("base_mismatch") && !has("evidence.jsonl") && !has("run.claim") && txt(E.STUB_PW_LOG) === ""'
check "AC8 that message renders the recorded ref JSON-quoted: --base pr-head was given, but … was frozen against config_base \"main\"" \
  'err.includes("--base pr-head was given, but ") && err.includes(` was frozen against config_base "main": the recorded source is the one read, so the run is refused; nothing was run`)'
RUN_ARGS="--base main" RUN_CWD="$RCB" run cfgbase-match "$FCB8" "$STUB"
check "AC8 run --base main on the same folder (the recorded ref): it runs normally, main's hook then one launch, PASS" \
  'rc === 0 && vc(0).verdict === "PASS" && txt(E.STUB_PW_LOG) === "main-reset\nlaunch\n" && !err.includes("base_mismatch")'
F8n="$(folder cfg-null-ac8 "$R" "$(stub_spec 69)")"
RUN_ARGS="--base main" run cfg-null-mismatch "$F8n" "$STUB"
check "AC8 run --base main on a folder frozen without --base (config_base null): exit 2 base_mismatch, nothing claimed or written" \
  'rc === 2 && err.includes("base_mismatch") && !has("evidence.jsonl") && !has("run.claim") && launches() === 0'
check "AC8 that message renders the null source verbatim: frozen against config_base null (the working tree)" \
  'err.includes("--base main was given, but ") && err.includes(" was frozen against config_base null (the working tree): the recorded source is the one read")'
F8l="$(folder cfg-legacy-ac8 "$R" "$(stub_spec 70)")"; strip_config_base "$F8l"
RUN_ARGS="--base main" run cfg-legacy-mismatch "$F8l" "$STUB"
check "AC8 run --base main on a legacy folder (no config_base recorded): exit 2 base_mismatch, nothing written" \
  'rc === 2 && err.includes("base_mismatch") && !has("evidence.jsonl") && !has("run.claim") && launches() === 0'
check "AC8 that message renders the missing key verbatim: frozen against config_base nothing (no config_base key)" \
  'err.includes("--base main was given, but ") && err.includes(" was frozen against config_base nothing (no config_base key): the recorded source is the one read")'
DIR="$TMP/none"; run help-base help
check "AC8 selvedge run help documents --base" 'rc === 0 && out.includes("--base <ref>") && out.includes("base_mismatch")'

echo "-- real Chromium: AC11–AC16, AC21"
HOME="$REAL_HOME" pw_require_or_skip; pwrc=$?
if [ "$pwrc" -eq 1 ]; then
  ko "playwright_install_failed under CI: no browser arm can run"
  finish
fi
if [ "$pwrc" -eq 0 ]; then
  PW="SELVEDGE_PLAYWRIGHT_MODULE=$PW_MODULE"

  F11="$(folder ac11 "$R" '{"criteria":[{"text":"Loading the price shows \"42\"","steps":[{"type":"goto","url":"$O/slow"},{"type":"click","locator":{"role":"button","name":"Load price"}},{"type":"read","property":"text","locator":{"testid":"price"}},{"type":"expect","op":"equals","value":"42"}]}]}')"
  run ac11 "$F11" "$PW"
  check "AC11 a value the server sends 1.5 s after the click: PASS after the stable wait and one re-read; the expect line records stable_wait: true" \
    'const reads = ev.filter((l) => l.type === "read"); const x = ev.find((l) => l.type === "expect"); rc === 0 && vc(0).verdict === "PASS" && x.stable_wait === true && x.outcome === "matched" && reads.length === 2 && reads[0].value === "pending" && reads[1].value === "42" && reads[1].stable_wait === true'

  # text-transform: the snapshot (DOM text) shows "Platform Admin"; innerText alone would read the
  # styled "PLATFORM ADMIN", a false FAIL on a correct page. Hidden text stays out; the style is gone after.
  PW_MODULE="$PW_MODULE" LIB="$LIB" node --input-type=module -e "
import { pathToFileURL } from 'node:url';
const { chromium } = await import(pathToFileURL(process.env.PW_MODULE).href);
const { readValue } = await import(pathToFileURL(process.env.LIB + '/runner/steps.mjs').href);
const b = await chromium.launch();
try {
  const page = await b.newPage();
  await page.setContent('<style>h1{text-transform:uppercase} .c{text-transform:capitalize}</style><h1 data-testid=\"h\">Platform Admin<span hidden> secret</span></h1><p data-testid=\"c\" class=\"c\">two words</p>');
  const out = [];
  for (const id of ['h', 'c']) out.push(await readValue(page, { type: 'read', property: 'text', locator: { testid: id } }));
  out.push(await page.evaluate(() => document.querySelectorAll('style').length));
  out.push(await page.evaluate(() => document.querySelector('h1').innerText));
  process.stdout.write(JSON.stringify(out));
} finally { await b.close(); }
" >"$TMP/tt.out" 2>"$TMP/tt.err"
  [ "$(cat "$TMP/tt.out")" = '["Platform Admin","two words",1,"PLATFORM ADMIN"]' ] \
    && ok "a text read ignores CSS text-transform (\"Platform Admin\" styled uppercase reads \"Platform Admin\", capitalize reads \"two words\"), keeps hidden text out, and removes its style after" \
    || ko "text-transform read: $(cat "$TMP/tt.out" "$TMP/tt.err")"

  FNS="$(folder neg-slow "$R" '{"criteria":[{"text":"Loading the price leaves it \"pending\"","polarity":"negative","steps":[{"type":"goto","url":"$O/slow"},{"type":"read","property":"text","locator":{"testid":"price"}},{"type":"click","locator":{"role":"button","name":"Load price"}},{"type":"read","property":"text","locator":{"testid":"price"}},{"type":"expect","op":"changed_from","value":false}]}]}')"
  run neg-slow "$FNS" "$PW"
  check "a negative check whose first read still holds (\"pending\") while a 1.5 s request is in flight: the stable wait runs anyway, the re-read sees \"42\", changed_from false is mismatched, FAIL (never an early PASS)" \
    'const x = ev.find((l) => l.type === "expect"); const reads = ev.filter((l) => l.type === "read"); rc === 1 && vc(0).verdict === "FAIL" && x.stable_wait === true && x.outcome === "mismatched" && reads[reads.length - 1].value === "42" && reads[reads.length - 1].stable_wait === true'

  FAL="$(folder at-load "$R" '{"criteria":[{"text":"Right after /slow-auto loads, the price reads \"pending\"","steps":[{"type":"goto","url":"$O/slow-auto"},{"type":"read","property":"text","locator":{"testid":"price"},"at_load":true},{"type":"expect","op":"equals","value":"pending"}]},{"text":"The /slow-auto price reads \"pending\" once the page settles","steps":[{"type":"goto","url":"$O/slow-auto"},{"type":"read","property":"text","locator":{"testid":"price"}},{"type":"expect","op":"equals","value":"pending"}]}]}')"
  run at-load "$FAL" "$PW"
  check "a read at_load on a page whose value a 1.5 s fetch replaces: PASS on the read as taken (one read, the expect has stable_wait false); the same read without at_load waits, re-reads \"42\" and FAILs" \
    'const of = (k) => ev.filter((l) => l.criterion === ids[k]); const r0 = of(0).filter((l) => l.type === "read"); const x0 = of(0).find((l) => l.type === "expect"); const r1 = of(1).filter((l) => l.type === "read"); vc(0).verdict === "PASS" && r0.length === 1 && r0[0].value === "pending" && x0.stable_wait === false && vc(1).verdict === "FAIL" && r1[r1.length - 1].value === "42"'

  FAB="$(folder absent "$R" '{"criteria":[{"text":"The greeting does not name alice","steps":[{"type":"goto","url":"$O/echo"},{"type":"read","property":"text","locator":{"testid":"echo"}},{"type":"expect","op":"absent","value":"alice"}]},{"text":"The greeting does not name nobody","steps":[{"type":"goto","url":"$O/echo"},{"type":"read","property":"text","locator":{"testid":"echo"}},{"type":"expect","op":"absent","value":"nobody"}]},{"text":"The empty value does not say error","steps":[{"type":"goto","url":"$O/controls"},{"type":"read","property":"text","locator":{"testid":"empty"}},{"type":"expect","op":"absent","value":"error"}]}]}')"
  run absent "$FAB" "$PW"
  check "expect absent: \"Hello, nobody\" without alice is PASS, with nobody is FAIL (read_value kept); on an empty read it is NOT_VERIFIABLE no_value_read, never PASS" \
    'vc(0).verdict === "PASS" && vc(1).verdict === "FAIL" && vc(1).read_value === "Hello, nobody" && vc(1).expected.op === "absent" && vc(2).verdict === "NOT_VERIFIABLE" && vc(2).reason === "no_value_read"'

  F12="$(folder ac12 "$R" '{"criteria":[{"text":"The greeting reads \"Hello, alice\"","steps":[{"type":"goto","url":"$O/echo"},{"type":"read","property":"text","locator":{"testid":"echo"}},{"type":"expect","op":"equals","value":"Hello, alice"}]},{"text":"Adding one leaves the count \"0\" unchanged","polarity":"negative","steps":[{"type":"goto","url":"$O/controls"},{"type":"read","property":"text","locator":{"testid":"count"}},{"type":"click","locator":{"role":"button","name":"Add one"}},{"type":"read","property":"text","locator":{"testid":"count"}},{"type":"expect","op":"changed_from","value":false}]}]}')"
  run ac12 "$F12" "$PW"
  check "AC12 a genuinely wrong value: exit 1, FAIL with read_value \"Hello, nobody\" and expected {equals, \"Hello, alice\"}, matched false (after the stable wait)" \
    'const c = vc(0); rc === 1 && c.verdict === "FAIL" && c.read_value === "Hello, nobody" && c.expected.op === "equals" && c.expected.value === "Hello, alice" && c.matched === false && ev.find((l) => l.criterion === ids[0] && l.type === "expect").stable_wait === true'
  check "AC15 a negative criterion whose counter goes 0 → 1 (changed_from false): FAIL" \
    'const c = vc(1); const reads = ev.filter((l) => l.criterion === ids[1] && l.type === "read"); c.verdict === "FAIL" && reads[0].value === "0" && reads[reads.length - 1].value === "1"'

  F13="$(folder ac13 "$R" '{"criteria":[
{"text":"Checkout shows the Total \"6\"","steps":[{"type":"goto","url":"$O/cart"},{"type":"click","locator":{"role":"button","name":"Open cart"}},{"type":"click","locator":{"role":"button","name":"Checkout"}},{"type":"read","property":"text","locator":{"testid":"total"}},{"type":"expect","op":"equals","value":"6"}]},
{"text":"The hidden action shows the count \"0\"","steps":[{"type":"goto","url":"$O/controls"},{"type":"wait_for","locator":{"testid":"count"},"state":"visible"},{"type":"click","locator":{"role":"button","name":"Hidden action"}},{"type":"read","property":"text","locator":{"testid":"count"}},{"type":"expect","op":"equals","value":"0"}]},
{"text":"The covered action shows the count \"covered clicked\"","steps":[{"type":"goto","url":"$O/controls"},{"type":"wait_for","locator":{"testid":"count"},"state":"visible"},{"type":"click","locator":{"role":"button","name":"Covered action"}},{"type":"read","property":"text","locator":{"testid":"count"}},{"type":"expect","op":"equals","value":"covered clicked"}]},
{"text":"The empty value reads \"x\"","steps":[{"type":"goto","url":"$O/controls"},{"type":"read","property":"text","locator":{"testid":"empty"}},{"type":"expect","op":"equals","value":"x"}]},
{"text":"Three clicks on Do nothing show the count \"0\"","steps":[{"type":"goto","url":"$O/controls"},{"type":"click","locator":{"role":"button","name":"Do nothing"}},{"type":"click","locator":{"role":"button","name":"Do nothing"}},{"type":"click","locator":{"role":"button","name":"Do nothing"}},{"type":"read","property":"text","locator":{"testid":"count"}},{"type":"expect","op":"equals","value":"0"}]},
{"text":"The home page url is \"/\"","steps":[{"type":"goto","url":"$O/"},{"type":"read","property":"url"},{"type":"expect","op":"equals","value":"$O/"}]}]}')"
  run ac13 "$F13" "$PW" SELVEDGE_STEP_TIMEOUT_MS=400
  check "AC13 step 2 clicks a locator that matches nothing: BLOCKED step_failed, failed_step 2 (not FAIL); its failed step line carries the error" \
    'const c = vc(0); const s = ev.find((l) => l.criterion === ids[0] && l.step === 2); rc === 2 && c.verdict === "BLOCKED" && c.reason === "step_failed" && c.failed_step === 2 && s.outcome === "failed" && typeof s.error === "string" && !ev.some((l) => l.criterion === ids[0] && l.step > 2)'
  check "AC13 a click on a hidden element: BLOCKED step_failed, failed_step 2" 'vc(1).verdict === "BLOCKED" && vc(1).reason === "step_failed" && vc(1).failed_step === 2'
  check "AC13 a click on a covered element: BLOCKED step_failed, failed_step 2" 'vc(2).verdict === "BLOCKED" && vc(2).reason === "step_failed" && vc(2).failed_step === 2'
  check "AC13 a read locator that resolves to an empty text: NOT_VERIFIABLE no_value_read (its read line value is \"\")" \
    'const r = ev.filter((l) => l.criterion === ids[3] && l.type === "read"); vc(3).verdict === "NOT_VERIFIABLE" && vc(3).reason === "no_value_read" && r[r.length - 1].value === ""'
  check "AC14 three clicks on the dead button: BLOCKED stuck_screen (STUCK_SCREEN_ACTIONS = 3), failed_step 3" \
    'vc(4).verdict === "BLOCKED" && vc(4).reason === "stuck_screen" && vc(4).failed_step === 3'
  check "AC13 the criteria after the failed ones still run: the last one PASSes" 'vc(5).verdict === "PASS"'

  F16="$(folder ac16 "$R" '{"criteria":[
{"text":"After a cookie is set, filling User shows \"Reversed: pohs-ecila\"","steps":[{"type":"goto","url":"$O/cookie?set=1"},{"type":"goto","url":"$O/echo"},{"type":"fill","locator":{"label":"User"},"value":"{{SHOP_USER}}"},{"type":"read","property":"text","locator":{"testid":"echo-reversed"}},{"type":"expect","op":"equals","value":"Reversed: pohs-ecila"}]},
{"text":"A fresh visit shows \"cookie: none\"","steps":[{"type":"goto","url":"$O/cookie"},{"type":"read","property":"text","locator":{"text":"cookie:"}},{"type":"expect","op":"equals","value":"cookie: none"}]},
{"text":"A blank user shows \"Hello, nobody\"","steps":[{"type":"goto","url":"$O/echo"},{"type":"fill","locator":{"label":"User"},"value":"{{SHOP_BLANK}}"},{"type":"read","property":"text","locator":{"testid":"echo"}},{"type":"expect","op":"equals","value":"Hello, nobody"}]}]}')"
  run ac16 "$F16" "$PW" SHOP_USER=alice-shop SHOP_BLANK=
  check "AC16 evidence: run_start first, one step line per executed step (criterion, step, type, locator, outcome, value, duration_ms) plus one stable-wait re-read per expect, one criterion_end per criterion, run_end last" \
    'const kinds = ev.map((l) => l.kind); const steps = ev.filter((l) => l.kind === "step"); const reread = (l) => l.type === "read" && l.stable_wait === true; rc === 0 && kinds[0] === "run_start" && kinds[kinds.length - 1] === "run_end" && ev.filter((l) => l.kind === "criterion_end").length === 3 && steps.filter((l) => !reread(l)).length === 12 && steps.filter(reread).length === 3 && steps.every((l) => ["criterion", "step", "type", "locator", "outcome", "value", "duration_ms"].every((k) => k in l))'
  check "AC16 the fill of {{SHOP_USER}} is written as {{SHOP_USER}} and the value appears in no evidence line; the page got the value (the reversed text PASSes)" \
    'const fl = ev.find((l) => l.criterion === ids[0] && l.type === "fill"); fl.value === "{{SHOP_USER}}" && !f("evidence.jsonl").includes("alice-shop") && !f("verdict.json").includes("alice-shop") && vc(0).verdict === "PASS"'
  check "AC16 a {{NAME}} whose value is empty is still written as the plan wrote it ({{SHOP_BLANK}})" \
    'ev.find((l) => l.criterion === ids[2] && l.type === "fill").value === "{{SHOP_BLANK}}" && vc(2).verdict === "PASS"'
  check "AC16 one end-state screenshot per criterion: screenshots/<criterion-id>.png, a PNG, named by its criterion_end line" \
    'ids.every((id) => { const e = ev.find((l) => l.kind === "criterion_end" && l.criterion === id); const p = path.join(E.DIR, "screenshots", id + ".png"); return e.screenshot === "screenshots/" + id + ".png" && fs.existsSync(p) && fs.readFileSync(p).subarray(1, 4).toString() === "PNG"; })'
  check "AC16 each criterion runs in a fresh context: the cookie criterion 1 set is absent in criterion 2" \
    'vc(1).verdict === "PASS" && vc(1).read_value === "cookie: none"'

  # wait_response against /sign-in-api: its buttons fetch /api/login (and /api/ok) from the page
  export WR_PASS_VALUE="wr-Pa55-q81z" API_PREFIX="apisess-7f3c9d-"
  SI='{"type":"goto","url":"$O/sign-in-api"},{"type":"fill","locator":{"label":"Email"},"value":"ada@example.com"}'
  SUBMIT='{"type":"click","locator":{"role":"button","name":"Submit"}}'
  CATCH='{"type":"wait_response","method":"POST","url":"$O/api/login"}'
  FWR="$(folder wait-response "$R" '{"criteria":[
{"text":"A wrong password answers 401","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"wrong-password"},'"$SUBMIT"','"$CATCH"',{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":401}]},
{"text":"The right password answers 401","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"{{WR_PASS}}"},'"$SUBMIT"','"$CATCH"',{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":401}]},
{"text":"The sign-in reply echoes \"nope\"","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"{{WR_PASS}}"},'"$SUBMIT"',{"type":"wait_response","method":"POST","url":"$O/api/login?trace=q-77-secret"},{"type":"read","property":"response_json:/echo"},{"type":"expect","op":"equals","value":"nope"}]},
{"text":"Signing in sets selvedge_api as \"set; HttpOnly; SameSite=Lax\"","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"{{WR_PASS}}"},'"$SUBMIT"','"$CATCH"',{"type":"read","property":"response_header:set-cookie"},{"type":"read","property":"response_set_cookie:selvedge_api"},{"type":"expect","op":"equals","value":"set; HttpOnly; SameSite=Lax"}]},
{"text":"A sign-in already answered when the wait starts reads 200","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"{{WR_PASS}}"},'"$SUBMIT"',{"type":"wait_for","locator":{"text":"status 200"},"state":"visible"},'"$CATCH"',{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":200}]},
{"text":"Check answers a sign-in with 200","steps":[{"type":"goto","url":"$O/sign-in-api"},{"type":"click","locator":{"role":"button","name":"Check"}},'"$CATCH"',{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":200}]},
{"text":"Trying twice answers the first attempt 401","steps":['"$SI"',{"type":"fill","locator":{"label":"Password"},"value":"{{WR_PASS}}"},{"type":"click","locator":{"role":"button","name":"Try twice"}},{"type":"wait_for","locator":{"text":"2 attempts done"},"state":"visible"},{"type":"wait_response","method":"POST","url":"$O/api/*"},{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":401}]},
{"text":"Check answers a JSON field ok equal to \"ok\"","steps":[{"type":"goto","url":"$O/sign-in-api"},{"type":"click","locator":{"role":"button","name":"Check"}},{"type":"wait_response","method":"GET","url":"$O/api/ok"},{"type":"read","property":"response_json:/ok"},{"type":"expect","op":"equals","value":"ok"}]},
{"text":"Ping answers 200","steps":[{"type":"goto","url":"$O/sign-in-api"},{"type":"click","locator":{"role":"button","name":"Ping"}},{"type":"wait_response","method":"GET","url":"$O/api/ok"},{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":200}]}]}')"
  [ -n "$FWR" ] && ok "setup: the wait_response plan freezes (the lint accepts wait_response after a click)" || ko "setup: folder wait-response: $(cat "$TMP/o/freeze-wait-response.err" "$TMP/o/init-wait-response.err" 2>/dev/null)"
  run wait-response "$FWR" "$PW" "WR_PASS=$WR_PASS_VALUE" SELVEDGE_STEP_TIMEOUT_MS=2000
  check "AC1 click Submit, wait_response POST /api/login, read response_status, expect equals 401: the fixture answers 401, read value 401, PASS (no request step in the plan)" \
    'const c = vc(0); c.verdict === "PASS" && c.read_value === 401 && c.matched === true && !JSON.parse(f("plan.json")).steps_by_criterion[ids[0]].steps.some((s) => s.type === "request")'
  check "AC2 the same plan when the app answers 200: FAIL, its evidence shows the expected value 401 and the read value 200" \
    'const c = vc(1); const r = ev.filter((l) => l.criterion === ids[1] && l.type === "read"); c.verdict === "FAIL" && c.read_value === 200 && c.expected.op === "equals" && c.expected.value === 401 && r[r.length - 1].value === 200'
  check "the wait_response step line records method, the url pattern, path, status, matched and body json, and no value" \
    'const l = ev.find((x) => x.criterion === ids[0] && x.type === "wait_response"); l && l.outcome === "ok" && l.value === null && l.response.method === "POST" && l.response.url === E.AURL + "/api/login" && l.response.path === "/api/login" && l.response.status === 401 && l.response.matched === 1 && l.response.body === "json"'
  check "AC3 response_json:/echo after wait_response reads the {{WR_PASS}} password the form submitted: the read value is written back as {{WR_PASS}}, and no evidence, verdict, stdout or stderr line holds the value or the url query" \
    'const r = ev.filter((l) => l.criterion === ids[2] && l.type === "read"); vc(2).verdict === "FAIL" && vc(2).read_value === "{{WR_PASS}}" && r.every((l) => l.value === "{{WR_PASS}}") && ![f("evidence.jsonl"), f("verdict.json"), out, err].some((t) => t.includes(E.WR_PASS_VALUE) || t.includes("q-77-secret"))'
  check "AC4 response_set_cookie:selvedge_api reads \"set; HttpOnly; SameSite=Lax\" (PASS); response_header:set-cookie of the same caught reply reads no value; no evidence, verdict, stdout or stderr line holds the cookie value" \
    'const r = ev.filter((l) => l.criterion === ids[3] && l.type === "read"); vc(3).verdict === "PASS" && vc(3).read_value === "set; HttpOnly; SameSite=Lax" && r[0].value === null && ![f("evidence.jsonl"), f("verdict.json"), out, err].some((t) => t.includes(E.API_PREFIX))'
  check "AC7 a response that arrived before the wait_response step started (a wait_for on its result came first) is still caught: 200, PASS" \
    'vc(4).verdict === "PASS" && vc(4).read_value === 200'
  check "AC8 an action that sets off no matching response in the step timeout: the criterion completes, NOT_VERIFIABLE no_value_read (never PASS, never BLOCKED); the step records status null, matched 0, and the read after it reads no value" \
    'const l = ev.find((x) => x.criterion === ids[5] && x.type === "wait_response"); const e = ev.find((x) => x.kind === "criterion_end" && x.criterion === ids[5]); const r = ev.filter((x) => x.criterion === ids[5] && x.type === "read"); vc(5).verdict === "NOT_VERIFIABLE" && vc(5).reason === "no_value_read" && e.outcome === "completed" && l.outcome === "ok" && l.response.status === null && l.response.matched === 0 && l.response.body === null && l.response.path === null && r.every((x) => x.value === null)'
  check "AC9 two matching responses (Try twice: 401, then 200): the first one is read (401, PASS) and the step line says 2 matched by the end of the step" \
    'const l = ev.find((x) => x.criterion === ids[6] && x.type === "wait_response"); vc(6).verdict === "PASS" && vc(6).read_value === 401 && l.response.matched === 2 && l.response.status === 401 && l.response.url === E.AURL + "/api/*"'
  check "AC10 response_json:/ok into a text body: NOT_VERIFIABLE no_value_read, and the wait_response record names why: body not_json (status 200)" \
    'const l = ev.find((x) => x.criterion === ids[7] && x.type === "wait_response"); vc(7).verdict === "NOT_VERIFIABLE" && vc(7).reason === "no_value_read" && l.response.body === "not_json" && l.response.status === 200 && l.response.path === "/api/ok"'
  check "a caught reply whose body the page never reads (Ping reads only the status) never hangs the run: its status reads 200 (PASS) and the record says body truncated (not read whole, so every body read reads no value)" \
    'const l = ev.find((x) => x.criterion === ids[8] && x.type === "wait_response"); vc(8).verdict === "PASS" && vc(8).read_value === 200 && l.response.status === 200 && l.response.body === "truncated"'
  node --input-type=module -e "
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { renderComment } = await import(pathToFileURL(process.env.SELVEDGE_LIB + '/comment-render.mjs').href);
const d = process.argv[1];
const j = (n) => JSON.parse(readFileSync(d + '/' + n, 'utf8'));
process.stdout.write(renderComment({ verdict: j('verdict.json'), plan: j('plan.json'), criteria: j('criteria.json').criteria, readValues: true }));
" "$FWR" >"$TMP/wr-comment.md" 2>"$TMP/wr-comment.err"
  if [ -s "$TMP/wr-comment.md" ] && ! grep -qF "$WR_PASS_VALUE" "$TMP/wr-comment.md" && grep -qF '"{{WR_PASS}}"' "$TMP/wr-comment.md" && ! grep -qF "$API_PREFIX" "$TMP/wr-comment.md" \
    && ! grep -qF 'q-77-secret' "$TMP/wr-comment.md" && grep -qF '`wait_response` POST /api/login' "$TMP/wr-comment.md" && grep -qF 'a cookie read is never published' "$TMP/wr-comment.md"; then
    ok "AC3/AC4 the comment (read_values on) shows the echoed password only as {{WR_PASS}}, never the value, the cookie value or the url query; a wait_response shows its method and path; a response_set_cookie read is never published"
  else
    ko "wait_response comment: $(cat "$TMP/wr-comment.err") $(grep -nE "wait_response|Read value|$WR_PASS_VALUE|$API_PREFIX|q-77" "$TMP/wr-comment.md" | head -8)"
  fi

  hits() { node -e 'fetch(process.argv[1]).then((r) => r.text()).then((t) => process.stdout.write(t.trim()))' "$AURL/control/hits?path=/api/login"; }
  WRONG='{"type":"fill","locator":{"label":"Password"},"value":"wrong-password"}'
  FWH="$(folder wr-with "$R" '{"criteria":[{"text":"Submitting a wrong password answers 401","steps":['"$SI"','"$WRONG"','"$SUBMIT"','"$CATCH"',{"type":"read","property":"response_status"},{"type":"expect","op":"equals","value":401}]}]}')"
  FWN="$(folder wr-without "$R" '{"criteria":[{"text":"Submitting a wrong password shows \"status 401\"","steps":['"$SI"','"$WRONG"','"$SUBMIT"',{"type":"read","property":"text","locator":{"testid":"result"}},{"type":"expect","op":"equals","value":"status 401"}]}]}')"
  h0="$(hits)"; run wr-with "$FWH" "$PW"; h1="$(hits)"
  check "AC13 setup: the plan with the wait_response step PASSes" 'vc(0).verdict === "PASS" && vc(0).read_value === 401'
  run wr-without "$FWN" "$PW"; h2="$(hits)"
  check "AC13 setup: the same plan without the wait_response step PASSes" 'vc(0).verdict === "PASS"'
  { [ -n "$h0" ] && [ "$((h1 - h0))" = "$((h2 - h1))" ] && [ "$((h1 - h0))" = "1" ]; } \
    && ok "AC13 a wait_response sends nothing: /control/hits?path=/api/login grows by 1 with the step and by 1 without it" || ko "AC13 hits: $h0 → $h1 (with) → $h2 (without)"

  R21="$TMP/repo21"; newrepo "$R21"
  printf -- '- Opening the cart and setting Quantity to 2 shows the Total "12"\n' | (cd "$R21" && bash "$CLI" criteria from-text) > "$TMP/modal-criteria.json" 2>/dev/null
  F21="$(cd "$R21" && env "SELVEDGE_PLANNER=bash $TESTS_DIR/fixtures/stub-planner.sh" STUB_PLANNER_MODE=modal STUB_PLANNER_LOG="$TMP/log-modal" "$PW" bash "$CLI" plan "$TMP/modal-criteria.json" 2>"$TMP/o/plan21.err")"
  RUN_CWD="$R21" run ac21 "$F21" "$PW"
  check "AC21 the modal plan frozen by stub-planner.sh mode modal (open the cart, fill Quantity 2, read total, expect \"12\"): PASS" \
    'rc === 0 && vc(0).verdict === "PASS" && vc(0).read_value === "12"'
else
  echo "  (browser arms skipped outside CI; the no-browser arms above decide)"
fi

echo "-- AC17 no model in any run"
check "AC17 the recording SELVEDGE_PLANNER and the PATH-stub claude recorded zero calls across every run above" \
  '!fs.existsSync(E.PLANNER_CALLS) && !fs.existsSync(E.CLAUDE_CALLS)'

finish
