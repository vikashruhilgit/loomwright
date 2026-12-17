// setup.mjs — `selvedge setup scan|snapshot|answer|propose|apply`, run by selvedge/bin/selvedge.
//
// Finds the settings selvedge.json needs from the repo and the running app, asks only what it could
// not find, and writes only after a yes. No model runs here: a scout agent (or a person) drives
// these commands, and every question, every proposal and every write is decided in this file.
//
//   selvedge setup scan [--origin <o>] [--session <dir>]
//       Writes nothing in the repo. Starts a session folder outside it (mkdtemp under the OS temp
//       dir) or continues the one given, gathers the facts (setup-scan.mjs), writes
//       <session>/findings.json and prints it. A remote origin gets no request until it is
//       confirmed (below).
//   selvedge setup snapshot <url> --session <dir> [--steps <prefix.json>]
//       The scout's only view of the app: runSnapshot (snapshot.mjs) under a config built in
//       memory — the existing selvedge.json's origins when that file is valid, plus the origin of
//       the findings when it is local or confirmed; always "read_only": true and no hooks — so the
//       guard refuses every request that is not a GET, HEAD or OPTIONS. Each call is one line of
//       <session>/snapshots.jsonl
//       and counts against the snapshot budget. A remote origin is refused, nothing launched,
//       unless it is confirmed.
//   selvedge setup answer <session> <question-id> <value>
//       Records one answer in <session>/answers.json ({"<question-id>": "<value>"}); the only
//       writer of that file. Meant for whoever asked the user (the /selvedge:setup command), never
//       for the scout.
//   selvedge setup propose <session>
//       Reads findings.json, the scout's <session>/report.json when there is one, and
//       answers.json; writes <session>/proposal.json and prints the summary. Its last stdout line
//       is always `setup: needs_owner (<n> questions)`, n counting every open question, the final
//       write confirmation included (so n is at least 1).
//   selvedge setup apply <session> --yes
//       The only writer in the repo. Refused (exit 2, nothing written) without --yes, with a
//       setting question still open, when the summary was not shown for the current answers
//       (proposal.json differs), or when selvedge.json changed since the scan (sha256). Then: the
//       `.selvedge/` ignore line (ensureIgnoreLine, env.mjs — its own notice keeps the
//       `selvedge env:` prefix), selvedge.json (a new file created exclusively; an existing one
//       replaced whole-or-not-at-all with only the shown edits, every other key as it was), and
//       .selvedge/profile.json rebuilt whole (nothing of an older one is kept), and
//       .selvedge/setup-answers.json, setup's own note of the answers that set nothing.
//
// "Confirmed" (a remote origin): the existing selvedge.json lists it with "allow_remote": true, or
// answers.json records `confirm_remote_origin` with that exact origin.
//
// Questions come from a closed list (QUESTION_IDS) and are decided here, never by a model: a setting
// with evidence, or one the existing selvedge.json sets and the scan does not contradict, is never
// a question. Each is {id, sentence, found, why, options, suggested}: one sentence ending in `?`,
// the suggested answer first.
//
// An answer is remembered, so a later setup with nothing changed proposes no edit and asks only
// `write`: `origin`, `confirm_remote_origin`, a ready URL and a sign-in text become settings of
// selvedge.json; `data_disposable` becomes an explicit "read_only" (yes → false, no → true); and
// the two answers that set nothing (`ready` = none, `sign_in_check` = skip: DECLINES) are kept in
// .selvedge/setup-answers.json ({schema_version, declined: [question id]}), a file only `apply`
// writes, only propose reads back (rememberedDeclines) and no planner is ever handed. A remembered
// decline counts only while the existing selvedge.json leaves that setting unset: once the file
// sets it, the file is what is checked, and a setting the scan contradicts is asked about.
//
// Split storage: selvedge.json gets only origins, allow_remote, allow_remote_mutation, read_only,
// ready and auth.signed_in_check. The planner hints go to .selvedge/profile.json (never committed):
//   {schema_version, generated_at, origin, pages: [{path, shows, evidence}],
//    api_calls: [{method, path, after}], sign_in: null | {page, marker}}
// Hooks the scout proposes are printed as text only and never written; approving a hook stays with
// `selvedge env approve`.
//
// The scout's report.json (every part optional):
//   {pages: [{path, shows: list|count|form|detail|other, evidence}],
//    sign_in: {page, marker: {url, locator}, evidence},
//    api_calls: [{method, path, after}], hooks_proposed: {seed?, reset?, auth_setup?}}
// Before anything of it is printed or written, every env-file value that is long enough to redact
// (SECRET_MIN_LENGTH, setup-scan.mjs) and is not an emitted host is replaced in every string of it
// by REDACTED (comment-render.mjs) — in every form envFacts returns it in (secretForms: a quoted
// value without its quotes, each line of a multi-line one, the user name and password of a URL or
// a `jdbc:` URL, the value of each `name=value` pair of a query or a connection string, an unquoted
// value up to its first `#`, every string inside a JSON array). Honest limit: that list is all of
// it. Any other part of a value, a value shorter than that, or one in a file the scan could not
// read (a link, too large, not parsable — named in the env evidence) is not redacted.
//
// Honest limit: the scout has a shell. "Only the command records answers" and "key names and hosts
// only" are rules for what this CLI reads and writes, pinned by tests; they are not a sandbox.
//
// Exit codes: 0 ok, 1 an operation failed, 2 a usage error or a refusal (said in plain words on
// stderr; `setup snapshot` passes snapshot's own codes through).
//
// Node >= 18, standard library only.
import { closeSync, lstatSync, mkdirSync, mkdtempSync, openSync, readFileSync, realpathSync, statSync, writeSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { validateSignedInCheck } from './auth-state.mjs';
import { REDACTED } from './comment-render.mjs';
import { canonicalJson } from './env-approvals.mjs';
import {
  CONFIG_FILE, EnvError, HOOK_KEYS, READY_DEFAULT_STATUS, UsageError, isLocalOrigin, isMain, parseCliArgs, parseOrigin, repoRoot, validateConfig,
} from './env-config.mjs';
import { ensureIgnoreLine } from './env.mjs';
import { SELVEDGE_DIR, prettyJson, runsLogPath, writeAtomic } from './plan-runs.mjs';
import { HEALTH_PATHS } from './runner/ready.mjs';
import { CONFIG_STATES, appFacts, configState, envFacts, originFact, pastRunFacts, sha256Of } from './setup-scan.mjs';

const MIN_NODE_MAJOR = 18;

export const SESSION_FILES = Object.freeze({ findings: 'findings.json', report: 'report.json', answers: 'answers.json', proposal: 'proposal.json' });
export const PROFILE_FILE = 'profile.json';
// Setup's own note of the answers that set nothing (DECLINES): beside the profile, never part of it.
export const SETUP_ANSWERS_FILE = 'setup-answers.json';
export const SETUP_ANSWERS_SCHEMA_VERSION = 1;
export const PROFILE_SCHEMA_VERSION = 1;
export const FINDINGS_SCHEMA_VERSION = 1;

// The closed list of question ids. `write` is the final confirmation: it is answered by
// `setup apply --yes`, never recorded.
export const Q = Object.freeze({
  confirm_remote_origin: 'confirm_remote_origin',
  origin: 'origin',
  data_disposable: 'data_disposable',
  ready: 'ready',
  sign_in_check: 'sign_in_check',
  write: 'write',
});
export const QUESTION_IDS = Object.freeze(Object.values(Q));
// Answer words.
const YES = 'yes';
const NO = 'no';
const NONE = 'none';
const SKIP = 'skip';
// The answers that set nothing in selvedge.json: the question, its answer word and the setting left
// unset. .selvedge/setup-answers.json remembers them, so the next setup does not ask again.
const DECLINES = Object.freeze({
  [Q.ready]: Object.freeze({ word: NONE, key: 'ready.url' }),
  [Q.sign_in_check]: Object.freeze({ word: SKIP, key: 'auth.signed_in_check' }),
});

// The settings setup manages in selvedge.json, in the order an edit list shows them.
const SETTING_KEYS = Object.freeze(['origins', 'allow_remote', 'allow_remote_mutation', 'read_only', 'ready.url', 'ready.status', 'auth.signed_in_check']);
// What a page shows (a planner hint).
export const SHOWS = Object.freeze(['list', 'count', 'form', 'detail', 'other']);
// The most of each list a report contributes, and the most characters of one text.
const MAX_REPORT_ITEMS = 50;
const MAX_REPORT_TEXT = 300;
const MAX_REPORT_BYTES = 1024 * 1024;

const USAGE = `Usage: selvedge setup <command>

Find the settings selvedge.json needs, ask only what could not be found, write only after a yes.

Commands:
  scan [--origin <o>] [--session <dir>]
        gather the facts (the existing selvedge.json, port and origin, whether the app answers,
        its ready URL, env key names and hosts, patterns in past runs) into a session folder
        outside the repo, and print them; writes nothing in the repo
  snapshot <url> --session <dir> [--steps <prefix.json>]
        the accessibility tree of a page, as \`selvedge snapshot\`, under a read-only config built
        in memory (the existing file's origins plus the scanned one when local or confirmed):
        only GET, HEAD and OPTIONS reach the app
  answer <session> <question-id> <value>
        record one answer (ids: ${QUESTION_IDS.filter((id) => id !== Q.write).join(', ')}); run by
        whoever asked the user, never by the scout
  propose <session>
        the summary: found, could not check, the proposed selvedge.json or edits, proposed hooks
        (text only), suggestions from past runs, answers given, open questions; ends with
        \`setup: needs_owner (<n> questions)\`
  apply <session> --yes
        the only writer: selvedge.json, .selvedge/profile.json, .selvedge/setup-answers.json
        and the .selvedge/ ignore line; refused without --yes, with a setting question open, or
        when selvedge.json changed

A remote origin gets no request until it is confirmed: \`answer <session> ${Q.confirm_remote_origin}
<origin>\`, or an existing selvedge.json that lists it with "allow_remote": true.

Exit codes: 0 ok, 1 an operation failed, 2 usage error or a refusal (nothing written).`;

function out(line = '') {
  process.stdout.write(`${line}\n`);
}

function err(line) {
  process.stderr.write(`selvedge setup: ${line}\n`);
}

function isPlainObject(v) {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

// Two settings compare by content (the one sorted-key JSON form, env-approvals.mjs); a setting
// that is not set equals only another that is not set.
function sameValue(a, b) {
  if (a === undefined || b === undefined) return a === b;
  return canonicalJson(a) === canonicalJson(b);
}

const orNull = (v) => (v === undefined ? null : v);

function real(p) {
  try {
    return realpathSync(p);
  } catch {
    return path.resolve(p);
  }
}

function isDirectory(p) {
  try {
    return statSync(p).isDirectory();
  } catch {
    return false;
  }
}

// The origin of an http(s) URL through the one origin parser, or null.
function originOf(url) {
  try {
    const u = new URL(url);
    const o = parseOrigin(u.origin);
    return o ? o.origin : null;
  } catch {
    return null;
  }
}

// ---- the session ---------------------------------------------------------------------------------
// The session folder for a scan: a new one outside the repo, or the existing one given.
function sessionDir(given, root, cwd) {
  if (given === undefined) return mkdtempSync(path.join(os.tmpdir(), 'selvedge-setup.'));
  const dir = path.resolve(cwd, given);
  if (!isDirectory(dir)) throw new UsageError(`--session ${given}: no such folder (run \`selvedge setup scan\` without --session to start one)`);
  const rel = path.relative(real(root), real(dir));
  if (rel === '' || (!rel.startsWith('..') && !path.isAbsolute(rel))) {
    throw new UsageError(`--session ${given} is inside the repo (${root}): a session lives outside it, so nothing is written in the repo before a yes`);
  }
  return dir;
}

// answers.json as an object ({} when there is none). Never the parse error's text.
function readAnswers(dir) {
  let raw;
  try {
    raw = readFileSync(path.join(dir, SESSION_FILES.answers), 'utf8');
  } catch (e) {
    if (e && e.code === 'ENOENT') return {};
    throw e;
  }
  let v;
  try {
    v = JSON.parse(raw);
  } catch {
    v = null;
  }
  if (!isPlainObject(v)) throw new UsageError(`${path.join(dir, SESSION_FILES.answers)} is not a JSON object; only \`selvedge setup answer\` writes it`);
  return v;
}

// loadSession(dirArg, cwd, { sameRepo }) → { dir, findings, current }. With `sameRepo`, the command
// must run in the repo the session was scanned in (it reads or writes that repo).
function loadSession(dirArg, cwd, { sameRepo = true } = {}) {
  const dir = path.resolve(cwd, dirArg);
  let findings;
  try {
    findings = JSON.parse(readFileSync(path.join(dir, SESSION_FILES.findings), 'utf8'));
  } catch {
    findings = null;
  }
  const shaped = isPlainObject(findings) && typeof findings.root === 'string'
    && ['config', 'origin', 'app', 'ready', 'env', 'past_runs'].every((k) => isPlainObject(findings[k]))
    && Array.isArray(findings.env.files) && Array.isArray(findings.env.hosts) && Array.isArray(findings.not_checked);
  if (!shaped) throw new UsageError(`${dirArg} is not a setup session (no readable ${SESSION_FILES.findings}); run \`selvedge setup scan\` first`);
  if (sameRepo) {
    const here = repoRoot(cwd) || cwd;
    if (real(here) !== real(findings.root)) throw new UsageError(`this session was scanned in ${findings.root}; run the command there (this is ${here})`);
  }
  return { dir, findings, current: currentSettings(findings.config) };
}

// ---- what the existing selvedge.json sets ---------------------------------------------------------
// currentSettings(config) → the managed settings the existing file sets, by SETTING_KEYS name (as
// the validator normalizes them; `read_only` only when the file writes the key), plus its `hooks`.
// {} when there is no valid file.
function currentSettings(config) {
  if (config.state !== CONFIG_STATES.valid) return {};
  const { values, raw } = config;
  return {
    origins: [...values.origins],
    allow_remote: values.allow_remote,
    allow_remote_mutation: values.allow_remote_mutation,
    read_only: 'read_only' in raw ? values.read_only : undefined,
    'ready.url': values.ready ? values.ready.url : undefined,
    'ready.status': values.ready ? values.ready.status : undefined,
    'auth.signed_in_check': values.auth && values.auth.signed_in_check ? values.auth.signed_in_check : undefined,
    hooks: raw.hooks,
  };
}

// True when the existing selvedge.json lists this remote origin with "allow_remote": true.
function listedRemote(current, origin) {
  return Array.isArray(current.origins) && current.origins.includes(origin) && current.allow_remote === true;
}

// confirmedRemote(session, origin) → true when the user has agreed to this exact remote origin.
function confirmedRemote(session, origin) {
  const { current } = session;
  if (listedRemote(current, origin)) return true;
  return readAnswers(session.dir)[Q.confirm_remote_origin] === origin;
}

// The origin that decides a list's remote flags: the remote one when the list holds one.
function widestOrigin(origins) {
  return origins.find((o) => !isLocalOrigin(o)) || origins[0];
}

// The remote flags of a config whose widest origin is `origin`. A remote origin reaches this only
// after its confirmation was checked, and is never mutated.
function remoteSettings(origin) {
  return {
    allow_remote: !isLocalOrigin(origin),
    allow_remote_mutation: false,
  };
}

// scoutConfig(session) → the { config, root, source } `setup snapshot` hands runSnapshot: the
// existing file's origins when it is valid, plus the origin of the findings (the one `setup scan`
// probed) when it is local or confirmed. So the scout can look at every origin the scan looked at,
// and at no remote origin nobody agreed to.
export function scoutConfig(session) {
  const { findings, current } = session;
  const found = typeof findings.origin.value === 'string' ? findings.origin.value : null;
  const origins = [...(current.origins || [])];
  const foundUsable = found !== null && (isLocalOrigin(found) || confirmedRemote(session, found));
  if (foundUsable && !origins.includes(found)) origins.push(found);
  if (origins.length === 0) {
    throw new UsageError(found === null
      ? 'no origin was found yet, so there is no page to open: answer the origin question, then scan again'
      : `${found} is remote and not confirmed (the ${Q.confirm_remote_origin} question is open), so there is no page to open`);
  }
  const config = validateConfig({
    schema_version: 1,
    origins,
    ...remoteSettings(widestOrigin(origins)),
    read_only: true, // the scout never changes the app
  });
  return { config, root: findings.root, source: 'selvedge setup (a read-only config built in memory)' };
}

// rememberedDeclines(root, current) → the question ids (of DECLINES) the last `setup apply`
// recorded in .selvedge/setup-answers.json, for the settings the existing selvedge.json leaves
// unset (a setting the file sets is judged by the scan, never by an old answer). [] when the note
// is absent, not a regular file (lstat: a link is never followed), too large or not that shape:
// the questions are then simply asked again.
function rememberedDeclines(root, current) {
  const file = path.join(root, SELVEDGE_DIR, SETUP_ANSWERS_FILE);
  try {
    const st = lstatSync(file);
    if (!st.isFile() || st.size > MAX_REPORT_BYTES) return [];
    const note = JSON.parse(readFileSync(file, 'utf8'));
    const list = isPlainObject(note) && Array.isArray(note.declined) ? note.declined : [];
    return Object.keys(DECLINES).filter((id) => list.includes(id) && current[DECLINES[id].key] === undefined);
  } catch {
    return [];
  }
}

// ---- the scout's report ---------------------------------------------------------------------------
// report.json as an object ({} when there is none), and a note when it could not be used.
function readReport(dir) {
  const file = path.join(dir, SESSION_FILES.report);
  let raw;
  try {
    if (statSync(file).size > MAX_REPORT_BYTES) return { report: {}, problem: `${SESSION_FILES.report} is over ${MAX_REPORT_BYTES} bytes and was not read` };
    raw = readFileSync(file, 'utf8');
  } catch (e) {
    if (e && e.code === 'ENOENT') return { report: {}, problem: null, absent: true };
    return { report: {}, problem: `${SESSION_FILES.report} could not be read` };
  }
  try {
    const v = JSON.parse(raw);
    if (isPlainObject(v)) return { report: v, problem: null };
  } catch {
    // the parse error can quote the file: none of it is kept
  }
  return { report: {}, problem: `${SESSION_FILES.report} is not a JSON object and was left out` };
}

// redactEnvValues(value, envValues) → the value with every env-file value, in every string of it,
// replaced by REDACTED (longest first, one pass: a marker is never scanned again).
export function redactEnvValues(value, envValues) {
  const secrets = [...new Set(envValues)].filter((s) => typeof s === 'string' && s !== '').sort((a, b) => b.length - a.length);
  if (!secrets.length) return value;
  const re = new RegExp(secrets.map((s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|'), 'g');
  const walk = (v) => {
    if (typeof v === 'string') return v.replace(re, REDACTED);
    if (Array.isArray(v)) return v.map(walk);
    if (isPlainObject(v)) return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, walk(x)]));
    return v;
  };
  return walk(value);
}

const textOf = (v) => (typeof v === 'string' ? v.slice(0, MAX_REPORT_TEXT) : '');
const pathOnly = (p) => p.split(/[?#]/)[0];
const isPath = (p) => typeof p === 'string' && p.startsWith('/');

function pagesOf(report) {
  const list = Array.isArray(report.pages) ? report.pages : [];
  return list.filter((p) => isPlainObject(p) && isPath(p.path)).slice(0, MAX_REPORT_ITEMS)
    .map((p) => ({ path: pathOnly(p.path), shows: SHOWS.includes(p.shows) ? p.shows : 'other', evidence: textOf(p.evidence) }));
}

// Method and path only, as the snapshot's `requests` list gives them (never a query, body or header).
function apiCallsOf(report) {
  const list = Array.isArray(report.api_calls) ? report.api_calls : [];
  return list.filter((c) => isPlainObject(c) && typeof c.method === 'string' && /^[A-Za-z]{3,10}$/.test(c.method) && isPath(c.path)).slice(0, MAX_REPORT_ITEMS)
    .map((c) => ({ method: c.method.toUpperCase(), path: pathOnly(c.path), after: textOf(c.after) }));
}

// The sign-in page and marker of a report: { page, marker, evidence, problem }. A marker is kept
// only when it is a usable auth.signed_in_check for these origins.
function signInOf(report, origins) {
  const s = isPlainObject(report.sign_in) ? report.sign_in : null;
  if (!s || !isPath(s.page)) return { page: null, marker: null, evidence: '', problem: null };
  const sign = { page: pathOnly(s.page), marker: null, evidence: textOf(s.evidence), problem: null };
  if (!isPlainObject(s.marker)) return sign;
  const marker = { url: s.marker.url, locator: s.marker.locator };
  try {
    validateSignedInCheck(validateConfig({ schema_version: 1, origins, allow_remote: true, auth: { signed_in_check: marker } }));
    sign.marker = marker;
  } catch (e) {
    if (!(e instanceof EnvError)) throw e;
    sign.problem = `sign-in marker (the report's marker cannot be an auth.signed_in_check: ${e.message})`;
  }
  return sign;
}

function hooksOf(report) {
  const given = isPlainObject(report.hooks_proposed) ? report.hooks_proposed : {};
  return Object.fromEntries(HOOK_KEYS.filter((k) => typeof given[k] === 'string' && given[k] !== '').map((k) => [k, given[k].slice(0, MAX_REPORT_TEXT)]));
}

// ---- questions ------------------------------------------------------------------------------------
function question(id, { sentence, found, why, suggested, others = [] }) {
  return { id, sentence, found, why, options: [suggested, ...others], suggested };
}

function confirmRemoteQuestion(origin, evidence) {
  return question(Q.confirm_remote_origin, {
    sentence: `May Selvedge open ${origin}, which is not on this machine, with read-only requests?`,
    found: `the origin ${origin} (${evidence}) is remote`,
    why: 'a remote app is real: nothing is requested from it until you agree, and then only GET, HEAD and OPTIONS reach it',
    suggested: origin,
    others: [NO],
  });
}

function originQuestion(findings) {
  return question(Q.origin, {
    sentence: 'Which address does your app answer on?',
    found: findings.origin.evidence,
    why: `every check opens only the origins ${CONFIG_FILE} lists`,
    suggested: 'http://localhost:3000',
  });
}

function dataQuestion(findings) {
  return question(Q.data_disposable, {
    sentence: "Is this app's data disposable, so that checks may change it?",
    found: `no data-store host recognised in the env and config files (${findings.env.evidence})`,
    why: 'with "read_only": true only GET, HEAD and OPTIONS reach the app and seed and reset never run',
    suggested: NO,
    others: [YES],
  });
}

function readyQuestion(origin, findings) {
  return question(Q.ready, {
    sentence: 'Which URL answers when your app is ready?',
    found: `${origin} answers, but ${findings.ready.evidence}`,
    why: `\`selvedge run\` polls it first, so a run does not fail because the app was still starting (tried: ${HEALTH_PATHS.join(', ')})`,
    suggested: NONE,
    others: [`${origin}/`],
  });
}

function signInQuestion(sign) {
  return question(Q.sign_in_check, {
    sentence: 'Which text is on the page only when you are signed in?',
    found: `a sign-in page at ${sign.page}, but nothing that shows a signed-in session`,
    why: '`selvedge run` uses it to tell a signed-out session from a failing check; the check is made on the origin\'s first page',
    suggested: SKIP,
  });
}

function writeQuestion(what) {
  return question(Q.write, {
    sentence: `Write these settings to ${CONFIG_FILE} and the planner hints to ${SELVEDGE_DIR}/${PROFILE_FILE}?`,
    found: what,
    why: 'nothing is written in the repo until you say yes',
    suggested: YES,
    others: [NO],
  });
}

// Why a recorded answer cannot be taken, or null.
function answerProblem(id, value) {
  switch (id) {
    case Q.confirm_remote_origin:
      return value === NO || (parseOrigin(value) && !isLocalOrigin(value)) ? null : `the value is the exact remote origin confirmed (scheme://host[:port]), or ${NO}`;
    case Q.origin:
      return parseOrigin(value) ? null : 'the value is an origin, exactly scheme://host[:port]';
    case Q.data_disposable:
      return value === YES || value === NO ? null : `the value is ${YES} or ${NO}`;
    case Q.ready:
      return value === NONE || originOf(value) !== null ? null : `the value is an http(s) URL, or ${NONE}`;
    case Q.sign_in_check:
      return value.trim() !== '' ? null : `the value is the text only a signed-in page shows, or ${SKIP}`;
    default:
      return `the ${Q.write} question is answered by \`selvedge setup apply <session> --yes\`, never recorded`;
  }
}

// ---- the proposal ---------------------------------------------------------------------------------
// One managed setting written into a selvedge.json object (`undefined` removes it; a `ready` with
// no url is removed whole, and an emptied parent goes with its last key).
function setSetting(file, key, value) {
  const [head, leaf] = key.split('.');
  if (leaf === undefined) {
    if (value === undefined) delete file[head];
    else file[head] = value;
    return;
  }
  const parent = isPlainObject(file[head]) ? { ...file[head] } : {};
  if (value === undefined) delete parent[leaf];
  else parent[leaf] = value;
  if (Object.keys(parent).length === 0 || (key === 'ready.url' && value === undefined)) delete file[head];
  else file[head] = parent;
}

// buildProposal(session) → the proposal object `propose` writes and prints and `apply` writes from.
// It reads the session's files and the repo's env files (for redaction only); it writes nothing.
function buildProposal(session) {
  const { findings, current } = session;
  // The answers of this session, over the declines the last apply remembered.
  const given = readAnswers(session.dir);
  const remembered = Object.fromEntries(rememberedDeclines(findings.root, current).filter((id) => given[id] === undefined).map((id) => [id, DECLINES[id].word]));
  const answers = { ...remembered, ...given };
  const { values: envValues } = envFacts(findings.root);
  const read = readReport(session.dir);
  let { report } = read;
  report = redactEnvValues(report, envValues);

  const fileValid = findings.config.state === CONFIG_STATES.valid;
  const blocked = findings.config.state === CONFIG_STATES.invalid
    ? `${CONFIG_FILE} is not valid (${findings.config.reason}): fix it or move it aside, then scan again`
    : null;
  const appAnswers = findings.app.answers === true;

  // The origin: the scan's, else the answered one. A remote origin the user refused is no origin.
  const origin = typeof findings.origin.value === 'string' ? findings.origin.value : orNull(answers[Q.origin]);
  const remote = origin !== null && !isLocalOrigin(origin);
  const confirmed = !remote || confirmedRemote(session, origin);
  const refused = remote && !confirmed && answers[Q.confirm_remote_origin] === NO;
  const usable = refused ? null : origin;

  // What the scan and the report found, per setting: { value, reason }.
  const evidenceFor = {};
  if (usable !== null && findings.origin.value === usable) {
    const listed = current.origins || [];
    evidenceFor.origins = { value: listed.includes(usable) ? listed : [...listed, usable], reason: findings.origin.evidence };
  }
  const origins = evidenceFor.origins ? evidenceFor.origins.value : current.origins || (usable !== null ? [usable] : null);
  const dataHost = Array.isArray(findings.env.remote_data_hosts) ? findings.env.remote_data_hosts[0] : undefined;
  if (dataHost) {
    evidenceFor.read_only = { value: true, reason: `${dataHost.key} names ${dataHost.host}, which is not local: checks must not change that data` };
  } else if (usable !== null && remote && !listedRemote(current, usable)) {
    evidenceFor.read_only = { value: true, reason: `${usable} is remote: only GET, HEAD and OPTIONS reach it` };
  }
  if (typeof findings.ready.url === 'string') {
    evidenceFor['ready.url'] = { value: findings.ready.url, reason: findings.ready.evidence };
    evidenceFor['ready.status'] = { value: findings.ready.status, reason: findings.ready.evidence };
  }
  const sign = signInOf(report, origins || []);
  if (sign.marker !== null) evidenceFor['auth.signed_in_check'] = { value: sign.marker, reason: sign.evidence || `the scout found it after ${sign.page}` };
  if (origins !== null) {
    const widest = widestOrigin(origins);
    const flags = remoteSettings(widest);
    const becomesRemote = flags.allow_remote && current.allow_remote !== true;
    evidenceFor.allow_remote = { value: flags.allow_remote, reason: flags.allow_remote ? `${widest} is remote` : 'every origin is local' };
    evidenceFor.allow_remote_mutation = {
      value: becomesRemote || current.allow_remote_mutation === undefined ? flags.allow_remote_mutation : current.allow_remote_mutation,
      reason: 'a remote app is never changed',
    };
  }
  const hasEvidence = (key) => evidenceFor[key] !== undefined;
  // Set by the existing file, and not contradicted: a ready URL is contradicted only when the app
  // answers and neither it nor any health path did. One the scan could not check (`ready.kept`:
  // the guard refused it, or its origin was not the one scanned) is not contradicted.
  const stillMatches = (key) => {
    if (!fileValid || current[key] === undefined) return false;
    if (key === 'ready.url' || key === 'ready.status') return !appAnswers || findings.ready.kept === true;
    return true;
  };
  const readyAnswer = answers[Q.ready] !== undefined && answers[Q.ready] !== NONE ? answers[Q.ready] : undefined;
  const markerText = answers[Q.sign_in_check] !== undefined && answers[Q.sign_in_check] !== SKIP ? answers[Q.sign_in_check] : undefined;
  const answeredValue = (key) => {
    switch (key) {
      case 'origins': return usable === null ? undefined : [usable];
      case 'read_only': return answers[Q.data_disposable] !== YES; // written either way, so the answer is remembered
      case 'ready.url': return readyAnswer;
      case 'ready.status': return readyAnswer === undefined ? undefined : READY_DEFAULT_STATUS;
      case 'auth.signed_in_check': return markerText === undefined || usable === null ? undefined : { url: `${usable}/`, locator: { text: markerText } };
      default: return undefined;
    }
  };
  const questionFor = (key) => {
    switch (key) {
      case 'origins': return originQuestion(findings);
      case 'read_only': return dataQuestion(findings);
      case 'ready.url': return appAnswers ? readyQuestion(usable, findings) : null;
      case 'auth.signed_in_check': return sign.page !== null ? signInQuestion(sign) : null;
      default: return null;
    }
  };

  const proposed = {};
  const reasons = {};
  const questions = [];
  for (const key of SETTING_KEYS) {
    const pick = evidenceFor[key]
      || (stillMatches(key) ? { value: current[key], reason: `${CONFIG_FILE} already has it` } : { value: answeredValue(key), reason: 'your answer, or the safe default while its question is open' });
    proposed[key] = pick.value;
    reasons[key] = pick.reason;
  }
  for (const key of SETTING_KEYS) {
    if (hasEvidence(key)) continue;
    if (stillMatches(key)) continue;
    const q = questionFor(key);
    if (q !== null) questions.push(q);
  }
  if (remote && !confirmed && !refused) {
    questions.unshift(confirmRemoteQuestion(origin, findings.origin.evidence));
  }

  // The file: the existing one with only the differing settings changed, or a new one.
  const edits = [];
  let config = null;
  if (origins !== null && blocked === null) {
    for (const key of SETTING_KEYS) {
      if (!sameValue(current[key], proposed[key])) edits.push({ key, from: orNull(current[key]), to: orNull(proposed[key]), reason: reasons[key] });
    }
    const raw = findings.config.raw || {};
    const draft = {
      ...raw, // every key setup does not manage (comment, auth.env, ready.timeout_s) stays as it was
      schema_version: 1, // the file apply writes
      hooks: current.hooks,
    };
    for (const e of edits) setSetting(draft, e.key, proposed[e.key]);
    config = JSON.parse(JSON.stringify(draft)); // drops the keys left undefined
    try {
      validateConfig(config);
    } catch (e) {
      if (!(e instanceof EnvError)) throw e;
      throw new UsageError(`the proposed ${CONFIG_FILE} is not valid (${e.reason}: ${e.message}); an answer holds a value ${CONFIG_FILE} cannot take`);
    }
  }

  const pages = pagesOf(report);
  const apiCalls = apiCallsOf(report);
  const hooksProposed = hooksOf(report);

  const found = [];
  const note = (what, value, evidence) => found.push({ what, value, evidence });
  note(CONFIG_FILE, findings.config.state, findings.config.reason ? `${findings.config.evidence}: ${findings.config.reason}` : findings.config.evidence);
  if (findings.port && findings.port.value !== null) note('port', findings.port.value, findings.port.evidence);
  if (origin !== null) note('origin', origin, findings.origin.value === origin ? findings.origin.evidence : 'your answer to the origin question');
  note('app', appAnswers ? 'answers' : findings.app.answers === false ? 'does not answer' : 'not checked', findings.app.evidence);
  if (hasEvidence('ready.url')) note('ready URL', findings.ready.url, findings.ready.evidence);
  note('env and config files', `${findings.env.files.length} file(s), key names only`, findings.env.evidence);
  for (const h of findings.env.hosts) note('host', `${h.key} names ${h.host}`, 'the key\'s name says it holds a host; only the host is kept');
  if (hasEvidence('read_only')) note('read_only', true, evidenceFor.read_only.reason);
  for (const p of pages) note('page', `${p.path} (${p.shows})`, p.evidence);
  if (sign.page !== null) note('sign-in page', sign.page, sign.evidence);
  if (sign.marker !== null) note('signed-in marker', `${JSON.stringify(sign.marker.locator)} at ${sign.marker.url}`, sign.evidence);
  for (const c of apiCalls) note('API call', `${c.method} ${c.path}`, c.after);

  const notChecked = [...findings.not_checked];
  const miss = (what) => {
    if (!notChecked.includes(what)) notChecked.push(what);
  };
  if (read.absent && appAnswers) for (const what of ['pages', 'sign-in marker', 'API calls']) miss(`${what} (no scout report in this session)`);
  if (read.problem) miss(`the scout's report (${read.problem})`);
  if (sign.problem) miss(sign.problem);
  if (usable !== null && findings.origin.value !== usable) miss(`the app at ${usable} (answered after the scan: run \`selvedge setup scan --session ${session.dir}\` again)`);

  const what = blocked !== null ? 'nothing: the existing file is not valid'
    : config === null ? 'nothing yet: no origin'
      : fileValid ? `${edits.length} edit(s) to ${CONFIG_FILE}` : `a new ${CONFIG_FILE}`;
  questions.push(writeQuestion(`${what}; ${pages.length} page(s) and ${apiCalls.length} API call(s) as planner hints`));
  const open = questions.filter((q) => q.id === Q.confirm_remote_origin || q.id === Q.write || answers[q.id] === undefined);
  // The declines still in force (the setting is still unset): what apply writes back, so the
  // answer survives a setup in which its question did not come up.
  const declined = Object.keys(DECLINES).filter((id) => answers[id] === DECLINES[id].word && proposed[DECLINES[id].key] === undefined);

  return {
    schema_version: 1,
    session: session.dir,
    root: findings.root,
    mode: blocked !== null ? 'blocked' : config === null ? 'none' : fileValid ? 'edit' : 'new',
    blocked,
    origin: usable,
    found,
    not_checked: notChecked,
    config,
    edits,
    hooks_proposed: hooksProposed,
    profile: {
      origin: usable,
      pages,
      api_calls: apiCalls,
      sign_in: sign.page === null ? null : { page: sign.page, marker: sign.marker },
    },
    declined,
    suggestions: Array.isArray(findings.past_runs.suggestions) ? findings.past_runs.suggestions : [],
    answers: given,
    remembered: Object.fromEntries(Object.entries(remembered).filter(([id]) => declined.includes(id))),
    questions: open,
  };
}

const show = (v) => (v === null ? '(not set)' : typeof v === 'string' ? v : JSON.stringify(v));

// The summary `propose` prints, one line per array entry (the status line is the caller's).
function summaryLines(proposal) {
  const lines = [`selvedge setup: session ${proposal.session}`, `repo: ${proposal.root}`, '', 'Found'];
  for (const f of proposal.found) lines.push(`  ${f.what}: ${show(f.value)}${f.evidence ? ` — ${f.evidence}` : ''}`);
  lines.push('', 'Could not check');
  if (proposal.not_checked.length === 0) lines.push('  nothing');
  for (const n of proposal.not_checked) lines.push(`  - ${n}`);
  lines.push('');
  if (proposal.mode === 'blocked') {
    lines.push(`Proposed ${CONFIG_FILE}: none — ${proposal.blocked}`);
  } else if (proposal.mode === 'none') {
    lines.push(`Proposed ${CONFIG_FILE}: none yet (no origin: answer the question below, then scan again)`);
  } else if (proposal.mode === 'new') {
    lines.push(`Proposed ${CONFIG_FILE} (a new file)`);
    for (const l of JSON.stringify(proposal.config, null, 2).split('\n')) lines.push(`  ${l}`);
    for (const e of proposal.edits) lines.push(`  why ${e.key}: ${e.reason}`);
  } else if (proposal.edits.length === 0) {
    lines.push(`Proposed edits to ${CONFIG_FILE}: none (every setting still matches)`);
  } else {
    lines.push(`Proposed edits to ${CONFIG_FILE} (every other key stays as it is)`);
    for (const e of proposal.edits) lines.push(`  ${e.key}: ${show(e.from)} → ${show(e.to)} (${e.reason})`);
  }
  const hooks = Object.entries(proposal.hooks_proposed);
  if (hooks.length) {
    lines.push('', 'Proposed hooks (text only: setup never writes a hook; approving stays with `selvedge env approve`)');
    for (const [name, cmd] of hooks) lines.push(`  ${name}: ${JSON.stringify(cmd)}`);
  }
  const { profile } = proposal;
  lines.push('', `Planner hints for ${SELVEDGE_DIR}/${PROFILE_FILE} (never committed)`);
  lines.push(`  ${profile.pages.length} page(s), ${profile.api_calls.length} API call(s), sign-in page: ${profile.sign_in === null ? 'none found' : profile.sign_in.page}`);
  lines.push('', `Suggestions from past runs (${path.relative(proposal.root, runsLogPath(proposal.root))}, read only: nothing is changed)`);
  if (proposal.suggestions.length === 0) lines.push('  none');
  for (const s of proposal.suggestions) lines.push(`  - ${s.text} (runs: ${s.run_ids.join(', ')})`);
  lines.push('', 'Answers given');
  const given = Object.entries(proposal.answers);
  const remembered = Object.entries(proposal.remembered);
  if (given.length + remembered.length === 0) lines.push('  none');
  for (const [id, value] of given) lines.push(`  ${id}: ${show(value)}`);
  for (const [id, value] of remembered) lines.push(`  ${id}: ${show(value)} (kept from the last setup; delete ${SELVEDGE_DIR}/${SETUP_ANSWERS_FILE} to be asked again)`);
  lines.push('', 'Open questions');
  proposal.questions.forEach((q, i) => {
    lines.push(`  ${i + 1}. [${q.id}] ${q.sentence}`);
    lines.push(`     found: ${q.found}`);
    lines.push(`     why: ${q.why}`);
    lines.push(`     options: ${q.options.map((o, k) => (k === 0 ? `${o} (suggested)` : o)).join(', ')}`);
  });
  return lines;
}

// ---- the commands ---------------------------------------------------------------------------------
async function cmdScan(args, { cwd }) {
  const { flags, positional } = parseCliArgs(args, { values: ['origin', 'session'] });
  if (positional.length) throw new UsageError(`unexpected argument: ${positional[0]}`);
  if (flags.origin !== undefined && !parseOrigin(flags.origin)) {
    throw new UsageError(`--origin ${JSON.stringify(flags.origin)} is not exactly scheme://host[:port] (http or https; no path, query or trailing slash)`);
  }
  const root = repoRoot(cwd) || cwd;
  const dir = sessionDir(flags.session, root, cwd);
  const config = configState(root);
  const session = { dir, current: currentSettings(config) };
  const answers = readAnswers(dir);
  const { port, origin } = originFact({ root, flag: orNull(flags.origin), config, answered: orNull(answers[Q.origin]) });
  const { app, ready, notChecked } = await appFacts({
    origin: origin.value,
    existingReady: config.state === CONFIG_STATES.valid ? config.values.ready : null,
    session,
    confirmedRemote,
  });
  const findings = {
    schema_version: FINDINGS_SCHEMA_VERSION,
    session: dir,
    root,
    scanned_at: new Date().toISOString(),
    config,
    port,
    origin,
    app,
    ready,
    env: envFacts(root).facts,
    past_runs: pastRunFacts(root),
    not_checked: notChecked,
  };
  writeAtomic(path.join(dir, SESSION_FILES.findings), prettyJson(findings));
  process.stdout.write(prettyJson(findings));
  err(`session ${dir}`);
  return 0;
}

async function cmdSnapshot(args, { cwd, env }) {
  const { flags, positional } = parseCliArgs(args, { values: ['session', 'steps'] });
  if (positional.length !== 1) throw new UsageError(positional.length ? `unexpected argument: ${positional[1]}` : 'setup snapshot needs a <url>');
  if (flags.session === undefined) throw new UsageError('setup snapshot needs --session <dir> (the folder `selvedge setup scan` printed)');
  const session = loadSession(flags.session, cwd);
  const url = positional[0];
  const origin = originOf(url);
  if (origin === null) throw new UsageError(`${JSON.stringify(url)} is not an http(s) URL`);
  if (!isLocalOrigin(origin) && !confirmedRemote(session, origin)) throw new UsageError(`${origin} is remote and not confirmed (the ${Q.confirm_remote_origin} question is open): nothing was launched`);
  const loaded = scoutConfig(session);
  // The session folder is where every call is counted, whatever a caller's run-folder or base pin says.
  const childEnv = { ...env };
  delete childEnv.SELVEDGE_RUN_DIR;
  delete childEnv.SELVEDGE_BASE;
  const { runSnapshot } = await import('./snapshot.mjs');
  const argv = [url, '--run-dir', session.dir, ...(flags.steps !== undefined ? ['--steps', flags.steps] : [])];
  const r = await runSnapshot(argv, { cwd, env: childEnv, loaded });
  process.stdout.write(r.stdout);
  process.stderr.write(r.stderr);
  return r.code;
}

function cmdAnswer(args, { cwd }) {
  const { positional } = parseCliArgs(args, {});
  if (positional.length !== 3) throw new UsageError('setup answer takes <session> <question-id> <value>');
  const [dirArg, id, value] = positional;
  if (!QUESTION_IDS.includes(id)) throw new UsageError(`unknown question id ${JSON.stringify(id)} (one of ${QUESTION_IDS.join(', ')}); nothing was recorded`);
  const problem = answerProblem(id, value);
  if (problem !== null) throw new UsageError(`${id}: ${problem}; nothing was recorded`);
  const session = loadSession(dirArg, cwd, { sameRepo: false });
  const answers = readAnswers(session.dir);
  answers[id] = value;
  writeAtomic(path.join(session.dir, SESSION_FILES.answers), prettyJson(answers));
  out(`selvedge setup: recorded ${id} in ${path.join(session.dir, SESSION_FILES.answers)}`);
  return 0;
}

function cmdPropose(args, { cwd }) {
  const { positional } = parseCliArgs(args, {});
  if (positional.length !== 1) throw new UsageError('setup propose takes one <session> folder');
  const session = loadSession(positional[0], cwd);
  const proposal = buildProposal(session);
  writeAtomic(path.join(session.dir, SESSION_FILES.proposal), prettyJson(proposal));
  for (const line of summaryLines(proposal)) out(line);
  const open = proposal.questions;
  out('');
  out(`setup: needs_owner (${open.length} questions)`);
  return 0;
}

function cmdApply(args, { cwd }) {
  const { flags, positional } = parseCliArgs(args, { booleans: ['yes'] });
  if (positional.length !== 1) throw new UsageError('setup apply takes one <session> folder');
  if (flags.yes !== true) throw new UsageError('setup apply writes only with --yes, given once the user has seen the summary and agreed; nothing was written');
  const session = loadSession(positional[0], cwd);
  const { findings } = session;
  const { root } = findings;
  const proposal = buildProposal(session);
  if (proposal.blocked !== null) throw new UsageError(`${proposal.blocked}; nothing was written`);
  const openSettings = proposal.questions.filter((q) => q.id !== Q.write);
  if (openSettings.length) throw new UsageError(`${openSettings.length} setting question(s) still open (${openSettings.map((q) => q.id).join(', ')}); nothing was written`);
  if (proposal.config === null) throw new UsageError('there is no proposed selvedge.json yet (no origin); nothing was written');
  let shown = null;
  try {
    shown = readFileSync(path.join(session.dir, SESSION_FILES.proposal), 'utf8');
  } catch {
    shown = null;
  }
  if (shown !== prettyJson(proposal)) {
    throw new UsageError(`the summary was not shown for these findings and answers: run \`selvedge setup propose ${positional[0]}\` again, then apply; nothing was written`);
  }
  const configFile = path.join(root, CONFIG_FILE);
  if (sha256Of(configFile) !== findings.config.sha256) throw new UsageError(`${configFile} changed since the scan: run \`selvedge setup scan\` again; nothing was written`);

  ensureIgnoreLine(root);
  if (findings.config.state === CONFIG_STATES.absent) {
    const fd = openSync(configFile, 'wx', 0o644); // 'wx': never replace a file that appeared meanwhile
    try {
      writeSync(fd, prettyJson(proposal.config));
    } finally {
      closeSync(fd);
    }
    out(`selvedge setup: wrote ${configFile}`);
  } else if (proposal.edits.length) {
    writeAtomic(configFile, prettyJson(proposal.config));
    out(`selvedge setup: updated ${configFile} (${proposal.edits.map((e) => e.key).join(', ')})`);
  } else {
    out(`selvedge setup: ${configFile} is unchanged (every setting still matches)`);
  }

  // The hints file is rebuilt whole from this session's proposal: nothing of an older file is kept.
  const profileFile = path.join(root, SELVEDGE_DIR, PROFILE_FILE);
  mkdirSync(path.dirname(profileFile), { recursive: true });
  let oldProfile = {};
  try {
    const old = JSON.parse(readFileSync(profileFile, 'utf8'));
    if (isPlainObject(old)) oldProfile = old;
  } catch {
    oldProfile = {};
  }
  const profile = { schema_version: PROFILE_SCHEMA_VERSION, generated_at: new Date().toISOString(), ...proposal.profile };
  writeAtomic(profileFile, prettyJson(profile));
  const dropped = Object.keys(oldProfile).filter((k) => !(k in profile));
  out(`selvedge setup: rebuilt ${profileFile}${dropped.length ? ` (not kept from the old file: ${dropped.join(', ')})` : ''}`);
  // Setup's own note, rewritten whole too: the declines still in force, and nothing else. It sits
  // beside the profile (never under runs/), and no planner reads it.
  const answersFile = path.join(root, SELVEDGE_DIR, SETUP_ANSWERS_FILE);
  writeAtomic(answersFile, prettyJson({ schema_version: SETUP_ANSWERS_SCHEMA_VERSION, declined: proposal.declined }));
  if (Object.keys(proposal.hooks_proposed).length) out('selvedge setup: the proposed hooks were not written; add them yourself, then run `selvedge env approve`');
  return 0;
}

async function main(argv, { cwd = process.cwd(), env = process.env } = {}) {
  const major = Number(String(process.versions.node).split('.')[0]);
  if (!(major >= MIN_NODE_MAJOR)) {
    err(`needs Node.js >= ${MIN_NODE_MAJOR} (this is ${process.versions.node})`);
    return 1;
  }
  const [cmd, ...rest] = argv;
  try {
    switch (cmd) {
      case 'scan': return await cmdScan(rest, { cwd });
      case 'snapshot': return await cmdSnapshot(rest, { cwd, env });
      case 'answer': return cmdAnswer(rest, { cwd });
      case 'propose': return cmdPropose(rest, { cwd });
      case 'apply': return cmdApply(rest, { cwd });
      case 'help': case '-h': case '--help':
        out(USAGE);
        return 0;
      case undefined:
        process.stderr.write(`${USAGE}\n`);
        return 2;
      default:
        throw new UsageError(`unknown setup command: ${cmd}`);
    }
  } catch (e) {
    if (e instanceof UsageError) {
      err(e.message);
      err('`selvedge setup help` lists the commands');
      return 2;
    }
    if (e instanceof EnvError) {
      err(`${e.reason}: ${e.message}`);
      return 2;
    }
    err(e && e.message ? e.message : String(e));
    return 1;
  }
}

// exitCode, not process.exit(): exiting at once can drop stdout still queued for a pipe.
if (isMain(import.meta.url)) process.exitCode = await main(process.argv.slice(2));
