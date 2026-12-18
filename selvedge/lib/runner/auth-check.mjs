// runner/auth-check.mjs — the login-wall check `selvedge run` makes once, before the first criterion.
//
// selvedge.json's `auth.signed_in_check` names a page on a listed origin and one plan-step locator
// that matches only when signed in. checkSignedIn opens ONE guarded context (route-guard.mjs) with
// the stored session (auth-state.mjs; none when no state file exists), goes to that page and passes
// when the locator matches at least one element within the step timeout. Anything else — the page
// answers >= 400, a redirect the guard refuses, the locator matching nothing (a login page instead),
// a stored session file Playwright would not load (auth-state.mjs stateFileProblem, read before any
// browser opens, or Playwright's own "storage state" refusal, isStorageStateError) — is needs_auth. A guarded browser that does not open is that failure's own reason
// (its EnvError's reason, else playwright_unavailable), never needs_auth.
//
// signedInGate decides what a failed check means for the run:
//   non-interactive (stdin is not a terminal, or `run --non-interactive`): one check only; a failure
//                  is needs_auth at once (every criterion BLOCKED; there is no retry loop)
//   interactive    on a failed check it says on stderr what is needed (`selvedge auth setup
//                  --headed`), reads exactly ONE line from stdin, checks exactly once more and either
//                  goes on or returns needs_auth. There is never a third check.
// `run` never signs in itself: it never runs the auth_setup hook (only `selvedge auth setup` does).
//
// Node >= 18, standard library only (Playwright is the caller's; never imported here).
import { isStorageStateError, stateFileProblem } from '../auth-state.mjs';
import { EnvError, REASONS, readOneLine } from '../env-config.mjs';
import { NAVIGATION_TIMEOUT_MS, STEP_TIMEOUT_MS, redactValues } from '../snapshot.mjs';
import { firstLine } from '../snapshot-playwright.mjs';
import { openGuardedContext } from './route-guard.mjs';
import { locate, navigate } from './steps.mjs';

const POLL_MS = 100;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// What a person can run to sign in (named in every needs_auth message). `base` is the run's recorded
// config_base (the ref name, null or undefined for the working tree): with one, both commands carry
// `--base <ref>`, so the sign-in reads the same selvedge.json (signed_in_check, auth_setup hook) the
// run reads, never the working tree's.
export function signInHint(base) {
  const b = typeof base === 'string' ? ` --base ${base}` : '';
  return `\`selvedge auth setup --headed${b}\` (you sign in, in a browser window), or \`selvedge auth setup${b}\` (the approved hooks.auth_setup)`;
}

// checkSignedIn({ chromium, config, storageState, stepTimeoutMs, secrets }) → Promise<
//   { signedIn: true } | { signedIn: false, reason, detail }>
//   storageState   the stored session's path, or null (the context then starts empty)
//   secrets        [{ name, value }] removed from `detail` (it is printed)
export async function checkSignedIn({ chromium, config, storageState = null, stepTimeoutMs = STEP_TIMEOUT_MS, secrets = [] }) {
  const { url, locator } = config.auth.signed_in_check;
  const clean = (text) => redactValues(text, secrets);
  const options = { chromium, config };
  if (typeof storageState === 'string') {
    const problem = stateFileProblem(storageState);
    if (problem) return { signedIn: false, reason: REASONS.needs_auth, detail: `the stored session ${storageState} ${problem}` };
    options.storageState = storageState;
  }
  let guard;
  try {
    guard = await openGuardedContext(options);
  } catch (e) {
    if (options.storageState && !(e instanceof EnvError) && isStorageStateError(e)) {
      return { signedIn: false, reason: REASONS.needs_auth, detail: `Playwright would not load the stored session ${storageState}: ${clean(firstLine(e))}` };
    }
    return { signedIn: false, reason: e instanceof EnvError ? e.reason : REASONS.playwright_unavailable, detail: `the guarded browser did not open for the sign-in check: ${clean(firstLine(e))}` };
  }
  const session = storageState ? 'with the stored session (it may have expired)' : 'with no stored session';
  try {
    const { page } = guard;
    page.setDefaultTimeout(stepTimeoutMs);
    page.setDefaultNavigationTimeout(NAVIGATION_TIMEOUT_MS);
    try {
      await navigate(page, url);
    } catch (e) {
      return { signedIn: false, reason: REASONS.needs_auth, detail: `the sign-in check page did not open ${session}: ${clean(firstLine(e))}` };
    }
    const deadline = Date.now() + stepTimeoutMs;
    for (;;) {
      let n = 0;
      try {
        n = await locate(page, locator).count();
      } catch {
        n = 0; // the page was navigating; look again
      }
      if (n > 0) return { signedIn: true };
      if (Date.now() >= deadline) break;
      await sleep(POLL_MS);
    }
    return { signedIn: false, reason: REASONS.needs_auth, detail: `${JSON.stringify(locator)} matched nothing at ${url} ${session}` };
  } finally {
    await guard.close();
  }
}

// signedInGate({ chromium, config, storageState, interactive, readLine, stepTimeoutMs, secrets, say, base })
//   → Promise<{ signedIn: true, checks } | { signedIn: false, reason, detail, checks }>
//   storageState   () → the stored session's path or null, asked before EACH check (a person may sign
//                  in between the two)
//   interactive    true only when someone can answer (the header); readLine is called only then
//   readLine       () → Promise<line | null>; one line from stdin by default (env-config.mjs readOneLine)
//   say            one stderr line (default `selvedge run: <line>`)
//   base           the run's recorded config_base, named in the sign-in hint (signInHint)
export async function signedInGate({
  chromium,
  config,
  storageState = () => null,
  interactive = false,
  readLine = readOneLine,
  stepTimeoutMs = STEP_TIMEOUT_MS,
  secrets = [],
  say = (line) => process.stderr.write(`selvedge run: ${line}\n`),
  base = null,
}) {
  const options = () => ({ chromium, config, storageState: storageState(), stepTimeoutMs, secrets });
  const first = await checkSignedIn(options());
  if (first.signedIn) return { signedIn: true, checks: 1 };
  if (first.reason !== REASONS.needs_auth) return { ...first, checks: 1 };
  say(`${REASONS.needs_auth}: not signed in: ${first.detail}`);
  if (!interactive) {
    say(`nobody can sign in here (stdin is not a terminal, or --non-interactive): every criterion is BLOCKED ${REASONS.needs_auth}. Sign in with ${signInHint(base)}, then run the plan again (selvedge run --replay <run-dir>)`);
    return { ...first, checks: 1 };
  }
  say(`sign in with ${signInHint(base)} in another terminal, then press Enter here: the sign-in is checked once more`);
  await readLine();
  const second = await checkSignedIn(options());
  if (second.signedIn) {
    say('signed in; the run goes on');
    return { signedIn: true, checks: 2 };
  }
  say(`${second.reason}: still not signed in: ${second.detail}; every criterion is BLOCKED ${second.reason}`);
  return { ...second, checks: 2 };
}
