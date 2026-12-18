// env.mjs — `selvedge env check|init|approve|hook`, run by selvedge/bin/selvedge.
//
// Exit codes (00-plan D7): 0 ok, 1 an operation failed, 2 usage error or BLOCKED. A BLOCKED outcome
// prints a stdout line `BLOCKED <reason>`; a config/usage problem names its reason on stderr. Every
// reason comes from REASONS in env-config.mjs.
//
// Node >= 18, standard library only.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { appendFileSync, closeSync, lstatSync, openSync, readFileSync, writeSync } from 'node:fs';
import path from 'node:path';
import {
  CONFIG_FILE, EnvError, HOOK_KEYS, READY_DEFAULT_TIMEOUT_S, REASONS, UsageError as CliUsageError, isLocalOrigin, isMain, loadConfig, parseCliArgs, readOneLine, repoRoot,
} from './env-config.mjs';
import { approvalState, hooksSha256, writeApproval } from './env-approvals.mjs';
import { probeHealthPaths } from './runner/ready.mjs';

const MIN_NODE_MAJOR = 18;

const USAGE = `Usage: selvedge env <command>

Commands:
  check [--base <ref>]     validate selvedge.json and report the hook approval state; with --base,
                           read the committed <ref>:selvedge.json instead of the working tree
  init [--port <N>] [--data-disposable]
                           write a local-only selvedge.json (http://localhost:<N>); never overwrites;
                           first adds .selvedge/ to .gitignore (once). Writes "read_only": true
                           unless the app's data is disposable (asked on a TTY, or --data-disposable);
                           offers a "ready" check when a health path answers on that port
  approve [--base <ref>]   show the hooks and their sha256, and record your approval (needs a TTY)
  hook <name> [--base <ref> [--base-name <name>]]
                           run an approved hook (${HOOK_KEYS.join(', ')}) at the repo root; only
                           when every origin is local; seed and reset never run under
                           "read_only": true. --base-name (set by \`selvedge run\`, which passes the
                           commit it resolved as --base) is the ref name its messages show

Exit codes: 0 ok, 1 an operation failed, 2 usage error or BLOCKED (a named reason on its own line).`;

const SCOPE_LINE =
  "scope: the guard covers the browser only; the verifier's shell is not behind the proxy (hooks and shell commands are not contained)";

// What an approval does and does not pin. Printed by `env approve` (and documented in the README's
// "Where approvals live"): the sha256 covers the hook command text only, never a file it runs.
const HOOK_PIN_LIMIT =
  'limit: the approval pins the hook command text, not the files it runs; a hook that calls a repo script (e.g. `bash seed.sh`) runs that script as it is in the current checkout, even with --base';

class UsageError extends Error {}

function err(line) {
  process.stderr.write(`selvedge env: ${line}\n`);
}

// A config/usage reason: stderr, exit 2.
function failReason(reason, message) {
  err(`${reason}: ${message}`);
  return 2;
}

// A BLOCKED outcome: `BLOCKED <reason>` on stdout, the detail on stderr, exit 2.
function blocked(reason, message) {
  process.stdout.write(`BLOCKED ${reason}\n`);
  err(`${reason}: ${message}`);
  return 2;
}

function out(line = '') {
  process.stdout.write(`${line}\n`);
}

// Parse `[--base <ref>]` / `[--port <N>]` style flags; positional args are returned in order.
function parseArgs(args, allowed) {
  const flags = {};
  const positional = [];
  for (let i = 0; i < args.length; i += 1) {
    const a = args[i];
    const eq = a.indexOf('=');
    const name = a.startsWith('--') ? (eq > 0 ? a.slice(2, eq) : a.slice(2)) : null;
    if (name === null) {
      positional.push(a);
      continue;
    }
    if (!allowed.includes(name)) throw new UsageError(`unknown option --${name}`);
    let value;
    if (eq > 0) {
      value = a.slice(eq + 1);
    } else {
      i += 1;
      if (i >= args.length) throw new UsageError(`--${name} needs a value`);
      value = args[i];
    }
    if (value === '') throw new UsageError(`--${name} needs a value`);
    flags[name] = value;
  }
  return { flags, positional };
}

function hasTty() {
  return Boolean(process.stdin.isTTY && process.stdout.isTTY);
}

// The approve command for the config a check actually read: `--base <ref>` when it read a base
// config, so running the hint as printed approves those hooks, never the working tree's.
function approveCommand(base) {
  return base === undefined ? 'selvedge env approve' : `selvedge env approve --base ${base}`;
}

function hookApprovalLine(state, base) {
  if (state.state === 'unapproved') {
    return `hook approval: unapproved (${state.detail}; run \`${approveCommand(base)}\`)`;
  }
  return `hook approval: ${state.state}`;
}

// ---- env check ---------------------------------------------------------------------------------
function cmdCheck(args) {
  const { flags, positional } = parseArgs(args, ['base']);
  if (positional.length) throw new UsageError(`unexpected argument: ${positional[0]}`);
  const { config, root, source } = loadConfig({ base: flags.base });
  const state = approvalState({ root, hooks: config.hooks });
  out(`config source: ${source}`);
  out('origins:');
  for (const o of config.origins) out(`  ${o} (${isLocalOrigin(o) ? 'local' : 'remote'})`);
  out(`allow_remote: ${config.allow_remote}`);
  out(`allow_remote_mutation: ${config.allow_remote_mutation}`);
  const names = Object.keys(config.hooks).sort();
  out(`hooks: ${names.length ? names.join(', ') : 'none'}`);
  for (const n of names) out(`  ${n}: ${JSON.stringify(config.hooks[n])}`);
  if (names.length) out(`hooks sha256: ${state.sha256}`);
  out(hookApprovalLine(state, flags.base));
  if (names.length && config.origins.some((o) => !isLocalOrigin(o))) {
    out('note: hooks never run while any origin is remote');
  }
  out(SCOPE_LINE);
  out('env check: ok');
  return 0;
}

// ---- env init ----------------------------------------------------------------------------------
export function validPort(s) {
  if (typeof s !== 'string' || !/^[0-9]{1,5}$/.test(s)) return null;
  const n = Number(s);
  return n >= 1 && n <= 65535 ? n : null;
}

// A port named in package.json scripts.dev or scripts.start: `--port N`, `--port=N`, `-p N`, `PORT=N`.
export function detectPort(dir) {
  let pkg;
  try {
    pkg = JSON.parse(readFileSync(path.join(dir, 'package.json'), 'utf8'));
  } catch {
    return null;
  }
  const scripts = pkg && typeof pkg.scripts === 'object' && pkg.scripts ? pkg.scripts : {};
  for (const key of ['dev', 'start']) {
    const s = scripts[key];
    if (typeof s !== 'string') continue;
    const m = s.match(/(?:--port(?:=|\s+)|(?:^|\s)-p\s+|(?:^|\s)PORT=)([0-9]{1,5})(?![0-9])/);
    if (m && validPort(m[1]) !== null) return { port: validPort(m[1]), from: `package.json scripts.${key}` };
  }
  return null;
}

// The line `env init` adds to the repo's .gitignore: run folders, evidence and runs.jsonl live
// under .selvedge/ and are never committed. These existing lines already ignore it.
const IGNORE_LINE = '.selvedge/';
const IGNORE_FORMS = Object.freeze([IGNORE_LINE, '.selvedge', '/.selvedge/', '/.selvedge']);

// Appends IGNORE_LINE to <dir>/.gitignore (creating it) unless a line already ignores .selvedge.
// Never changes init's exit code: a .gitignore that cannot be read or written is a warning.
export function ensureIgnoreLine(dir) {
  const file = path.join(dir, '.gitignore');
  try {
    let text = '';
    try {
      text = readFileSync(file, 'utf8');
    } catch (e) {
      if (!e || e.code !== 'ENOENT') throw e;
    }
    if (text.split(/\r?\n/).some((l) => IGNORE_FORMS.includes(l.trim()))) return;
    appendFileSync(file, `${text !== '' && !text.endsWith('\n') ? '\n' : ''}${IGNORE_LINE}\n`);
    out(`selvedge env: added ${IGNORE_LINE} to ${file}`);
  } catch (e) {
    err(`warning: could not add ${IGNORE_LINE} to ${file}: ${e && e.message}`);
  }
}

// The health paths env init offers as a `ready` check: the first that answers 2xx on the chosen
// origin (runner/ready.mjs probeHealthPaths, through the guard proxy), or null. Never fails init.
async function findReadyUrl(origin) {
  try {
    return await probeHealthPaths({ origin });
  } catch (e) {
    err(`warning: the health paths could not be tried: ${e && e.message}`);
    return null;
  }
}

async function cmdInit(args) {
  let parsed;
  try {
    // --data-disposable is a boolean flag, so this uses the shared parser, not the value-only one
    parsed = parseCliArgs(args, { values: ['port'], booleans: ['data-disposable'] });
  } catch (e) {
    if (e instanceof CliUsageError) throw new UsageError(e.message);
    throw e;
  }
  const { flags, positional } = parsed;
  if (positional.length) throw new UsageError(`unexpected argument: ${positional[0]}`);
  const dir = repoRoot() || process.cwd();
  // First, before the selvedge.json check and the port detection, so a repo whose selvedge.json
  // exists (or whose init fails port_required) still gets the line.
  ensureIgnoreLine(dir);
  const file = path.join(dir, CONFIG_FILE);
  let exists = true;
  try {
    lstatSync(file);
  } catch {
    exists = false;
  }
  if (exists) {
    err(`refusing to overwrite ${file}: it already exists (edit it, or move it aside and re-run)`);
    return 1;
  }

  let port = null;
  let from = '';
  if (flags.port !== undefined) {
    port = validPort(flags.port);
    if (port === null) throw new UsageError(`--port must be a number from 1 to 65535 (got ${JSON.stringify(flags.port)})`);
    from = '--port';
  } else {
    const found = detectPort(dir);
    if (found) {
      ({ port, from } = found);
    } else if (hasTty()) {
      process.stdout.write('selvedge env init: the local port your app listens on: ');
      const answer = await readOneLine();
      port = validPort(answer === null ? '' : answer.trim());
      from = 'prompt';
    }
  }
  if (port === null) {
    return failReason(
      REASONS.port_required,
      'no port given or detected; pass --port <N> (no --port/-p/PORT= found in package.json scripts.dev or scripts.start)',
    );
  }

  // read_only unless the user says the app's data is disposable (only y / yes counts; no TTY and no
  // flag ⇒ read_only). The disposable answer omits the key (today's file shape).
  let disposable = flags['data-disposable'] === true;
  if (!disposable && hasTty()) {
    process.stdout.write("Is this app's data disposable (safe for checks to change)? [y/N] ");
    const answer = await readOneLine();
    disposable = answer !== null && /^(y|yes)$/i.test(answer.trim());
  }

  const origin = `http://localhost:${port}`;
  const config = {
    schema_version: 1,
    origins: [origin],
    allow_remote: false,
    allow_remote_mutation: false,
  };
  if (!disposable) config.read_only = true;

  // the ready check: offered on a TTY, a note without one, nothing when no health path answers
  const found = await findReadyUrl(origin);
  if (found !== null) {
    if (hasTty()) {
      process.stdout.write(`Use ${found.url} as the ready check? [Y/n] `);
      const answer = await readOneLine();
      if (answer !== null && /^(|y|yes)$/i.test(answer.trim())) {
        config.ready = { url: found.url, status: found.status, timeout_s: READY_DEFAULT_TIMEOUT_S };
      }
    } else {
      out(`note: ${found.url} answered ${found.status}; add it as "ready" in selvedge.json to check it before each run`);
    }
  }
  const fd = openSync(file, 'wx', 0o644); // 'wx': never replace a file that appeared meanwhile
  try {
    writeSync(fd, `${JSON.stringify(config, null, 2)}\n`);
  } finally {
    closeSync(fd);
  }
  out(`selvedge env: wrote ${file} (origin http://localhost:${port}, port from ${from})`);
  out(`selvedge env: read_only: ${config.read_only === true ? 'on (only GET, HEAD and OPTIONS reach the app; seed and reset never run)' : 'off (the app\'s data is disposable)'}`);
  if (config.ready) out(`selvedge env: ready: ${config.ready.url} (status ${config.ready.status}, timeout ${config.ready.timeout_s}s)`);
  return 0;
}

// ---- env approve -------------------------------------------------------------------------------
async function cmdApprove(args) {
  const { flags, positional } = parseArgs(args, ['base']);
  if (positional.length) throw new UsageError(`unexpected argument: ${positional[0]}`);
  if (!hasTty()) {
    return failReason(REASONS.approve_requires_tty, 'approving hooks needs an interactive terminal; nothing was written');
  }
  const { config, root, source } = loadConfig({ base: flags.base });
  const names = Object.keys(config.hooks).sort();
  if (names.length === 0) {
    out('selvedge env: selvedge.json has no hooks; nothing to approve');
    return 0;
  }
  const state = approvalState({ root, hooks: config.hooks });
  out(`config source: ${source}`);
  out(`repo: ${state.identity}`);
  out('hooks (each runs as `bash -c <command>` at the repo root, with your permissions):');
  for (const n of names) {
    const cmd = config.hooks[n];
    const one = createHash('sha256').update(cmd, 'utf8').digest('hex');
    // JSON-quoted so control characters or escape sequences in a command cannot hide what runs.
    out(`  ${n}: ${JSON.stringify(cmd)}`);
    out(`    sha256: ${one}`);
  }
  out(`hooks sha256 (what is recorded): ${hooksSha256(config.hooks)}`);
  out(HOOK_PIN_LIMIT);
  if (config.origins.some((o) => !isLocalOrigin(o))) out('note: hooks never run while any origin is remote');
  if (state.state === 'approved') {
    out('selvedge env: these hooks are already approved; nothing to do');
    return 0;
  }
  process.stdout.write('Approve these hooks for this repo? [y/N] ');
  const answer = await readOneLine();
  if (answer === null || !/^(y|yes)$/i.test(answer.trim())) {
    out('');
    out('selvedge env: not approved; nothing was written');
    return 1;
  }
  const file = writeApproval({ root, identity: state.identity, sha256: state.sha256 });
  out(`selvedge env: approved; recorded in ${file}`);
  return 0;
}

// ---- env hook ----------------------------------------------------------------------------------
function cmdHook(args) {
  const { flags, positional } = parseArgs(args, ['base', 'base-name']);
  if (positional.length !== 1) throw new UsageError(`env hook takes one hook name (${HOOK_KEYS.join(', ')})`);
  const name = positional[0];
  if (!HOOK_KEYS.includes(name)) throw new UsageError(`unknown hook: ${name} (one of ${HOOK_KEYS.join(', ')})`);
  if (flags['base-name'] !== undefined && flags.base === undefined) throw new UsageError('--base-name names the ref a --base commit was resolved from; it needs --base');
  // the ref a person approves and reruns with: the name `selvedge run` resolved --base from, else --base
  const baseName = flags['base-name'] !== undefined ? flags['base-name'] : flags.base;
  const { config, root, source } = loadConfig({ base: flags.base, baseName });
  // the commit read is shown, but always after the ref name a person recognises
  const shownSource = `${flags['base-name'] !== undefined ? `${baseName} at ` : ''}${source}`;
  err(`config source: ${shownSource}`);
  const remote = config.origins.filter((o) => !isLocalOrigin(o));
  if (remote.length) {
    return blocked(REASONS.env_hooks_remote_origin, `hooks never run while an origin is remote (${remote.join(', ')})`);
  }
  if (!Object.prototype.hasOwnProperty.call(config.hooks, name)) {
    out(`selvedge env: no ${name} hook in selvedge.json; nothing to run`);
    return 0;
  }
  // read_only: a seed or reset hook changes the app's data, so it never runs (approved or not)
  if (config.read_only === true && (name === 'seed' || name === 'reset')) {
    return blocked(REASONS.env_hooks_read_only, `selvedge.json (${shownSource}) has "read_only": true, so the ${name} hook never runs; auth_setup is unaffected`);
  }
  const state = approvalState({ root, hooks: config.hooks });
  if (state.state !== 'approved') {
    return blocked(REASONS.env_hooks_unapproved, `${state.detail}; run \`${approveCommand(baseName)}\` in a terminal`);
  }
  err(`running hook ${name} at ${root}`);
  const res = spawnSync('bash', ['-c', config.hooks[name]], { cwd: root, stdio: 'inherit' });
  if (res.error) {
    err(`hook ${name} could not start: ${res.error.message}`);
    return 1;
  }
  if (res.status !== 0) {
    err(`hook ${name} failed (${res.signal ? `signal ${res.signal}` : `exit ${res.status}`})`);
    return 1;
  }
  return 0;
}

async function main(argv) {
  const major = Number(String(process.versions.node).split('.')[0]);
  if (!(major >= MIN_NODE_MAJOR)) {
    err(`needs Node.js >= ${MIN_NODE_MAJOR} (this is ${process.versions.node})`);
    return 1;
  }
  const [cmd, ...rest] = argv;
  try {
    switch (cmd) {
      case 'check': return cmdCheck(rest);
      case 'init': return await cmdInit(rest);
      case 'approve': return await cmdApprove(rest);
      case 'hook': return cmdHook(rest);
      case 'help': case '-h': case '--help':
        out(USAGE);
        return 0;
      case undefined:
        process.stderr.write(`${USAGE}\n`);
        return 2;
      default:
        throw new UsageError(`unknown env command: ${cmd}`);
    }
  } catch (e) {
    if (e instanceof UsageError) {
      err(e.message);
      process.stderr.write(`\n${USAGE}\n`);
      return 2;
    }
    if (e instanceof EnvError) return e.blocked ? blocked(e.reason, e.message) : failReason(e.reason, e.message);
    err(e && e.message ? e.message : String(e));
    return 1;
  }
}

// exitCode, not process.exit(): exiting at once can drop stdout still queued for a pipe. Guarded, so
// `selvedge setup` (setup.mjs, setup-scan.mjs) can import detectPort, validPort and ensureIgnoreLine
// without running the command.
if (isMain(import.meta.url)) process.exitCode = await main(process.argv.slice(2));
