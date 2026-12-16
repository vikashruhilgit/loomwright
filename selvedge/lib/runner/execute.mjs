// runner/execute.mjs — one criterion of a frozen plan, in its own guarded browser context.
//
// executeCriterion opens a FRESH guarded context (openGuardedContext, route-guard.mjs) for the one
// criterion, runs its steps through the one executor (steps.mjs), writes one evidence line per
// executed step through `write` (the run's appendEvidence), takes one end-state screenshot
// (screenshots/<criterion-id>.png in the run folder) and always closes the context. No cookie,
// storage or page state carries from one criterion to the next. With a stored sign-in session
// (`storageState`, auth-state.mjs; run.mjs passes it only when the file exists) every criterion's
// context starts from that same saved state, never from the previous criterion's cookies.
//
// How a criterion ends (its criterion_end outcome):
//   completed     every step ran; the verdict comes from its reads and expects (verdict.mjs)
//   step_failed   a step threw (a locator matching nothing or more than one element, a hidden or
//                 covered click target, a navigation answered >= 400, a step timeout); failed_step
//                 is its 0-based index and nothing after it runs
//   stuck_screen  STUCK_SCREEN_ACTIONS consecutive action steps each left the page exactly as it
//                 was (same url and accessibility tree); failed_step is the last of them
//   blocked       the guarded context could not be opened (its reason; needs_auth when Playwright
//                 refused the stored session; else playwright_unavailable); or a request step was
//                 refused by a guard layer (its reason: host_not_allowed, remote_mutation_refused,
//                 ...; failed_step is that step); or, under read_only, any request the page sent was
//                 refused read_only_mutation_refused (below)
//
// Read-only refusals (selvedge.json "read_only": true): a click, a form submit or a page script can
// send a non-read request no step awaits, so after EVERY step the guard's blocks are checked for a new
// read_only_mutation_refused record; one found after step i ends the criterion BLOCKED at i (it also
// replaces a step_failed / stuck_screen at i, since the refusal is why that step failed) and nothing
// after it runs. Under read_only an action step is followed by a short network-quiet wait
// (READ_ONLY_QUIET_MS without a request in flight, bounded by STABLE_TIMEOUT_MS), so the request a
// click or submit sends at once is seen after that step. After the last step the network is first let
// go quiet (waitStable, bounded by STABLE_TIMEOUT_MS; read_only only) and the blocks are checked once
// more: a record found only then ends the criterion at its last action step. stderr names the method and the origin. A documented
// limit: a request the page starts after that quiet wait ended is still refused by the guard but is
// not seen by the criterion's outcome.
//
// Request steps (steps.mjs sendRequest): the criterion keeps its last reply (status, text, content
// type) for the response_* reads after it; the next request replaces it, and nothing carries to the
// next criterion. A request is neither counted as an action nor resets the stuck-screen count: it
// does not change the screen.
//
// wait_response steps (action-responses.mjs): the recorder is armed on the page once, before the
// first step, and every action step (isActionStep) marks its index before it runs, so a response
// that arrives before the wait_response step starts is still caught. The step sends nothing: it
// waits up to the step timeout for the first response matching its method and url whose request
// started at or after the criterion's last action before it, and that response becomes the
// criterion's last reply (state.reply) for the response_* reads after it. Nothing matching in time
// leaves no reply (state.replyMissed): a later response read reads no value (NOT_VERIFIABLE
// no_value_read), never a failed step. A response the guard answered is BLOCKED with the guard's
// reason, as a request step's is. Like a request, a wait_response is not an action for the
// stuck-screen count and does not reset it.
//
// Stable wait: every expect after a read waits before it is judged, whether its first read would
// match or not (a negative check such as `changed_from` would otherwise PASS on a read taken before
// an in-flight side effect landed). First the network goes idle (no
// request in flight for NETWORK_QUIET_MS, counted on the page's request / requestfinished /
// requestfailed events — Playwright's `networkidle` load state resolves at once after a load, so a
// fetch started by a later click would not be waited for), then the DOM settles (two equal
// page.content() reads DOM_SETTLE_MS apart), both within STABLE_TIMEOUT_MS. The criterion's last
// read runs again (a second read line, stable_wait: true) and the expect is judged on it alone. A value
// that arrives by a timer alone, with no request and a DOM unchanged for longer than the settle
// time, is not waited for (a documented limit). A read with `at_load: true` (the lint allows it only
// before the criterion's first action, in a positive criterion) skips the wait: its expect is judged
// on the read as taken, the state right after the page loaded. A value the page replaced before
// `goto` returned (its load event) is not seen (a documented limit).
//
// Trace (`run --trace`): the context is traced (DOM snapshots, no screenshots: an image of a typed
// value cannot be redacted, no sources) and, before it closes, the trace is written to a private
// temp folder, redacted by redactTraceZip (trace-redact.mjs) into traces/<criterion-id>.zip in the
// run folder, and the raw zip deleted. With a stored session, its cookie and localStorage values are
// redacted too (auth-state.mjs sessionValues; the trace records the context's storage state). A trace that cannot be redacted whole is dropped, never kept;
// stderr says `trace: <path> (redacted)` or `trace: dropped (<why>)`. Without --trace nothing is
// traced.
//
// Node >= 18, standard library only (Playwright is the caller's).
import { mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { isStorageStateError, sessionValues } from '../auth-state.mjs';
import { EnvError, REASONS } from '../env-config.mjs';
import { ACTION_TYPES, isActionStep } from '../plan-steps.mjs';
import { NAVIGATION_TIMEOUT_MS, redactValues } from '../snapshot.mjs';
import { firstLine } from '../snapshot-playwright.mjs';
import { armActionResponses } from './action-responses.mjs';
import { CRITERION_OUTCOMES, EVIDENCE_KINDS, STEP_OUTCOMES, stepLine } from './evidence.mjs';
import { openGuardedContext } from './route-guard.mjs';
import { GuardRefusal, expectMatches, readEntry, readValue, runStep } from './steps.mjs';
import { redactTraceZip } from './trace-redact.mjs';

// Consecutive no-change action steps that make a criterion stuck_screen.
export const STUCK_SCREEN_ACTIONS = 3;
export const STABLE_TIMEOUT_MS = 5000;
export const NETWORK_QUIET_MS = 500;
export const DOM_SETTLE_MS = 500;
// Under read_only: how long an action step waits with no request in flight before the next step, so
// the request the action sent at once has reached the guard (header). Shorter than NETWORK_QUIET_MS.
export const READ_ONLY_QUIET_MS = 100;
export const SCREENSHOTS_DIR = 'screenshots';
export const TRACES_DIR = 'traces';

const POLL_MS = 50;

// The guard reason that ends a criterion whatever step was running when it was recorded (header).
const READ_ONLY_REFUSAL = REASONS.read_only_mutation_refused;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// The requests a page has in flight, from its own request events.
export function trackRequests(page) {
  const pending = new Set();
  page.on('request', (r) => pending.add(r));
  page.on('requestfinished', (r) => pending.delete(r));
  page.on('requestfailed', (r) => pending.delete(r));
  return { inFlight: () => pending.size };
}

// waitNetworkQuiet(tracker, { quietMs, deadline, pollMs }) → Promise<boolean>: true once no request
// has been in flight for quietMs, false when the deadline came first.
async function waitNetworkQuiet(tracker, { quietMs, deadline, pollMs = POLL_MS }) {
  let quietSince = null;
  while (Date.now() < deadline) {
    const none = tracker.inFlight() === 0;
    if (!none) quietSince = null;
    else if (quietSince === null) quietSince = Date.now();
    if (quietSince !== null && Date.now() - quietSince >= quietMs) return true;
    await sleep(pollMs);
  }
  return false;
}

// waitStable(page, tracker, { timeoutMs }) → Promise<boolean>: true when the network went idle and
// the DOM settled within the time (see the header), false when the time ran out first.
export async function waitStable(page, tracker, { timeoutMs = STABLE_TIMEOUT_MS } = {}) {
  const deadline = Date.now() + timeoutMs;
  const idle = await waitNetworkQuiet(tracker, { quietMs: NETWORK_QUIET_MS, deadline });
  if (!idle) return false;
  let before = await page.content();
  while (Date.now() + DOM_SETTLE_MS <= deadline) {
    await sleep(DOM_SETTLE_MS);
    const now = await page.content();
    if (now === before) return true;
    before = now;
  }
  return false;
}

// What "the screen" is for stuck-screen detection: the url and the body's accessibility tree (which
// carries input values and checked states, unlike the HTML). null when it cannot be read.
async function screenState(page, timeout) {
  try {
    return `${page.url()}\n${await page.locator('body').ariaSnapshot({ timeout })}`;
  } catch {
    return null;
  }
}

// A file name for a criterion id (ids are c-<12 hex>; anything else is made safe).
function fileName(id, ext) {
  return `${String(id).replace(/[^A-Za-z0-9._-]/g, '_')}.${ext}`;
}

// Stops the context's tracing into a private temp folder and keeps only the redacted copy,
// traces/<criterion-id>.zip. Never throws: a failure drops the trace.
async function keepTrace({ context, id, runDir, secrets, storageState }) {
  const say = (line) => process.stderr.write(`selvedge run: ${id}: trace: ${redactValues(line, secrets)}\n`);
  let tmp = null;
  try {
    tmp = mkdtempSync(path.join(os.tmpdir(), 'selvedge-trace-'));
    const raw = path.join(tmp, 'raw.zip');
    await context.tracing.stop({ path: raw });
    const rel = path.join(TRACES_DIR, fileName(id, 'zip'));
    mkdirSync(path.join(runDir, TRACES_DIR), { recursive: true });
    // the stored session's cookie and localStorage values are redacted wherever the trace holds them
    const values = typeof storageState === 'string' ? sessionValues(storageState) : [];
    const res = redactTraceZip(raw, path.join(runDir, rel), { secrets, values });
    say(res.kept ? `${rel} (redacted)` : `dropped (${res.why})`);
  } catch (e) {
    say(`dropped (${firstLine(e)})`);
  } finally {
    if (tmp !== null) rmSync(tmp, { recursive: true, force: true });
  }
}

// executeCriterion({ id, steps, resolved, chromium, config, runDir, secrets, stepTimeoutMs, write,
//                    trace, storageState }) → Promise<criterion_end line>
//   steps     the plan's steps AS GIVEN (what the evidence records)
//   resolved  the same steps with {{NAME}} resolved (what drives the page)
//   write     appends one evidence line (the run's appendEvidence)
//   trace     true for `run --trace` (the header's Trace paragraph)
//   storageState  the stored sign-in session's path, or null (the context then starts empty)
export async function executeCriterion({ id, steps, resolved, chromium, config, runDir, secrets = [], stepTimeoutMs, write, trace = false, storageState = null }) {
  const end = (outcome, reason = null, failedStep = null, screenshot = null) => ({
    kind: EVIDENCE_KINDS.criterion_end,
    criterion: id,
    outcome,
    reason,
    failed_step: failedStep,
    screenshot,
  });

  const options = { chromium, config };
  if (typeof storageState === 'string') options.storageState = storageState;
  let guard;
  try {
    guard = await openGuardedContext(options);
  } catch (e) {
    process.stderr.write(`selvedge run: ${id}: the guarded browser did not open: ${redactValues(firstLine(e), secrets)}\n`);
    // Playwright refusing the stored session is needs_auth (sign in again), not a missing Playwright
    if (options.storageState && !(e instanceof EnvError) && isStorageStateError(e)) return end(CRITERION_OUTCOMES.blocked, REASONS.needs_auth);
    return end(CRITERION_OUTCOMES.blocked, e instanceof EnvError ? e.reason : REASONS.playwright_unavailable);
  }

  let tracing = false;
  if (trace) {
    try {
      await guard.context.tracing.start({ screenshots: false, snapshots: true, sources: false });
      tracing = true;
    } catch (e) {
      process.stderr.write(`selvedge run: ${id}: trace: dropped (tracing did not start: ${redactValues(firstLine(e), secrets)})\n`);
    }
  }

  let result = null;
  try {
    const { page } = guard;
    page.setDefaultTimeout(stepTimeoutMs);
    page.setDefaultNavigationTimeout(NAVIGATION_TIMEOUT_MS);
    const tracker = trackRequests(page);
    // armed before the first step: a response that lands before its wait_response step is caught
    const responses = armActionResponses(page, { watch: resolved.filter((s) => s && s.type === 'wait_response'), bodyWaitMs: stepTimeoutMs });
    let lastAction = -1; // the index of the criterion's last action step so far
    const state = { reply: null }; // the criterion's last request reply
    const ctx = { state, blocks: guard.blocks };
    const reads = [];
    let lastRead = -1;
    let before = null; // the screen before the next action (null: take it then)
    let unchanged = 0; // consecutive actions that changed nothing

    // A new read-only refusal since the last check → the criterion's BLOCKED end at step `at`, else null.
    let scanned = 0;
    let readOnlyRecord = null;
    const readOnlyEnd = (at) => {
      for (; scanned < guard.blocks.length; scanned += 1) {
        const b = guard.blocks[scanned];
        if (b && b.reason === READ_ONLY_REFUSAL) {
          readOnlyRecord = b;
          scanned = guard.blocks.length;
          return end(CRITERION_OUTCOMES.blocked, READ_ONLY_REFUSAL, at);
        }
      }
      return null;
    };

    const failed = (i, t0, e) => {
      write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.failed, durationMs: Date.now() - t0, error: firstLine(e) }));
      return end(CRITERION_OUTCOMES.step_failed, REASONS.step_failed, i);
    };

    for (let i = 0; i < resolved.length && result === null; i += 1) {
      if (i > 0) {
        // the read-only check after step i - 1 (header)
        result = readOnlyEnd(i - 1);
        if (result !== null) break;
      }
      const step = resolved[i];
      const t0 = Date.now();
      if (isActionStep(step)) {
        responses.mark(i);
        lastAction = i;
      }

      if (step.type === 'wait_response') {
        let caught;
        try {
          caught = await responses.wait({ method: step.method, url: step.url, after: lastAction, timeoutMs: stepTimeoutMs, blocks: guard.blocks });
        } catch (e) {
          write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.failed, durationMs: Date.now() - t0, error: firstLine(e) }));
          result = e instanceof GuardRefusal ? end(CRITERION_OUTCOMES.blocked, e.reason, i) : end(CRITERION_OUTCOMES.step_failed, REASONS.step_failed, i);
          break;
        }
        if (caught.reply === null) {
          // nothing matched in time: no reply, so a later response read reads no value (header)
          state.reply = null;
          state.replyMissed = true;
        } else {
          state.reply = caught.reply;
          state.replyMissed = false;
        }
        write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.ok, durationMs: Date.now() - t0, caught }));
        continue;
      }

      if (step.type === 'read') {
        let value;
        try {
          value = await readValue(page, step, state);
        } catch (e) {
          result = failed(i, t0, e);
          break;
        }
        reads.push(readEntry(step, value));
        lastRead = i;
        write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.ok, value, durationMs: Date.now() - t0 }));
        continue;
      }

      if (step.type === 'expect') {
        const atLoad = lastRead >= 0 && resolved[lastRead].at_load === true;
        let matched = lastRead >= 0 && !atLoad ? null : expectMatches(step, reads);
        let waited = false;
        if (lastRead >= 0 && !atLoad) {
          // the stable wait, then the last read once more (header)
          waited = true;
          try {
            await waitStable(page, tracker);
          } catch {
            // the page could not be read while waiting: re-read anyway; the read decides
          }
          before = null;
          const tr = Date.now();
          let again;
          try {
            again = await readValue(page, resolved[lastRead], state);
          } catch (e) {
            result = failed(lastRead, tr, e);
            break;
          }
          reads[reads.length - 1] = readEntry(resolved[lastRead], again);
          write(stepLine({ criterion: id, index: lastRead, step: steps[lastRead], outcome: STEP_OUTCOMES.ok, value: again, durationMs: Date.now() - tr, stableWait: true }));
          matched = expectMatches(step, reads);
        }
        write(stepLine({
          criterion: id,
          index: i,
          step: steps[i],
          outcome: matched ? STEP_OUTCOMES.matched : STEP_OUTCOMES.mismatched,
          durationMs: Date.now() - t0,
          stableWait: waited,
        }));
        continue;
      }

      if (step.type === 'request') {
        let reply;
        try {
          reply = await runStep(page, step, ctx);
        } catch (e) {
          write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.failed, durationMs: Date.now() - t0, error: firstLine(e) }));
          result = e instanceof GuardRefusal ? end(CRITERION_OUTCOMES.blocked, e.reason, i) : end(CRITERION_OUTCOMES.step_failed, REASONS.step_failed, i);
          break;
        }
        write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.ok, durationMs: Date.now() - t0, status: reply.status }));
        continue;
      }

      const action = ACTION_TYPES.includes(step.type);
      if (action && before === null) before = await screenState(page, stepTimeoutMs);
      try {
        await runStep(page, step);
      } catch (e) {
        result = failed(i, t0, e);
        break;
      }
      write(stepLine({ criterion: id, index: i, step: steps[i], outcome: STEP_OUTCOMES.ok, durationMs: Date.now() - t0 }));
      if (action && config.read_only === true) {
        // the request this action sent at once reaches the guard before the read-only check (header)
        await waitNetworkQuiet(tracker, { quietMs: READ_ONLY_QUIET_MS, deadline: Date.now() + STABLE_TIMEOUT_MS, pollMs: 20 });
      }
      if (!action) {
        // goto / wait_for: a new page or a wait, not an action that could be stuck
        before = null;
        unchanged = 0;
        continue;
      }
      const after = await screenState(page, stepTimeoutMs);
      unchanged = after !== null && after === before ? unchanged + 1 : 0;
      before = after;
      if (unchanged >= STUCK_SCREEN_ACTIONS) {
        process.stderr.write(`selvedge run: ${id}: steps ${i - STUCK_SCREEN_ACTIONS + 1}..${i}: ${STUCK_SCREEN_ACTIONS} actions in a row left the screen unchanged\n`);
        result = end(CRITERION_OUTCOMES.stuck_screen, REASONS.stuck_screen, i);
      }
    }
    if (result !== null && result.outcome !== CRITERION_OUTCOMES.blocked && result.failed_step !== null) {
      // a step that failed (or a stuck screen) because the guard refused what it sent is read-only BLOCKED
      result = readOnlyEnd(result.failed_step) || result;
    }
    if (result === null && config.read_only === true && resolved.length > 0) {
      try {
        await waitStable(page, tracker); // before the post-loop read-only check
      } catch {
        // the page could not be read while waiting: check anyway
      }
      if (lastAction < 0) lastAction = resolved.length - 1; // no action step: the refusal is the last step's
      if (result === null) result = readOnlyEnd(lastAction);
    }
    if (result === null) result = end(CRITERION_OUTCOMES.completed);
    if (result.reason === READ_ONLY_REFUSAL) {
      const rec = readOnlyRecord || guard.blocks.find((b) => b && b.reason === READ_ONLY_REFUSAL) || {};
      process.stderr.write(`selvedge run: ${id}: ${READ_ONLY_REFUSAL}: ${redactValues(`${rec.method || '?'} ${rec.origin || '?'} (step ${result.failed_step}; selvedge.json has "read_only": true, so only GET, HEAD and OPTIONS reach the app)`, secrets)}\n`);
    }

    // the end-state screenshot (a failure to take it leaves screenshot null)
    const rel = path.join(SCREENSHOTS_DIR, fileName(id, 'png'));
    try {
      mkdirSync(path.join(runDir, SCREENSHOTS_DIR), { recursive: true });
      await page.screenshot({ path: path.join(runDir, rel), timeout: stepTimeoutMs });
      result.screenshot = rel;
    } catch (e) {
      process.stderr.write(`selvedge run: ${id}: no end-state screenshot: ${redactValues(firstLine(e), secrets)}\n`);
    }
  } finally {
    if (tracing) await keepTrace({ context: guard.context, id, runDir, secrets, storageState: options.storageState });
    await guard.close();
  }
  if (guard.blocks.length) {
    const seen = [...new Set(guard.blocks.map((b) => `${b.reason} ${b.host}`))];
    process.stderr.write(`selvedge run: ${id}: the guard refused ${guard.blocks.length} request(s): ${seen.join(', ')}\n`);
  }
  return result;
}
