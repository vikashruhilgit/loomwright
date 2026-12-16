# Supervisor Job: Selvedge `read_only` mode and a `ready` check before `selvedge run`

## Environment
- **Project:** L20 (lane clone of loomwright)
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-23-100810-selvedge-read-only-mode-and-ready-check.md
- **Base commit:** 7c6d331796b6a6e1cb234e80e7c2f0b7acbd33fb

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Selvedge is Node >= 18 ESM, standard library only (`env-config.mjs` header: "Node >= 18, standard library only"); both keys need only `node:http` / `node:net` / `node:tls`, all built in |
| 2 | Dependency Availability | GO | No new dependency; Playwright stays injected (`route-guard.mjs` never imports it) |
| 3 | Architecture Fit | GO | One config validator (`validateConfig`), one closed reason list (`REASONS`), two independent guard layers (proxy + route) that each keep their own method set — both keys slot into these existing seams |
| 4 | Scope vs Supervisor Capability | CAUTION | ~19 files modify + 4 create, but each change is small and all share `env-config.mjs`'s config shape; one worker (split would collide on `env-config.mjs`, `README.md`, `CHANGELOG.md`) |
| 5 | Hard Blockers | CAUTION | The plan needs files outside the requirement's `## Touches` (`lib/runner/execute.mjs`, `lib/runner/steps.mjs`, `lib/comment-render.mjs`, new `lib/runner/ready.mjs`, new tests/fixture, the evidence file) — recorded in `## Scope widening` for the coordinator |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add two `selvedge.json` keys — `read_only` (refuse every non-read browser request, local origins included, and every seed/reset hook) and `ready` (poll a health URL through the guard before `selvedge run` launches anything) — with `env init`, `doctor` and README support.

**Problem Statement:**
A developer pointing Selvedge at a local app that reads shared databases needs to say "never change this app's data", and needs a run against an app that is not up to say so plainly.
Currently, the method check in `lib/runner/proxy.mjs` and `lib/runner/route-guard.mjs` applies only to non-local origins (`!isLocalOrigin(target) && !SAFE_METHODS.has(...)`), so a POST to localhost that writes a shared database passes; and `selvedge run` has no readiness check, so a down app most likely shows as `step_failed` on the first `goto`.
Success looks like: under `"read_only": true` every POST/PUT/PATCH/DELETE (and any other non-read method) is refused on every origin and the criterion is BLOCKED `read_only_mutation_refused`; seed/reset hooks are BLOCKED `env_hooks_read_only`; with `ready` set, a run against a down app ends with every criterion BLOCKED `target_not_ready` and no browser launched.

## Design decisions
- decision: how the `ready` poll reaches the app (T2 — new module `selvedge/lib/runner/ready.mjs`)
  chosen: send each poll GET through the runner-owned guard proxy (`startProxy` from `proxy.mjs`): plain-HTTP as an absolute-form request to the proxy; https as `CONNECT host:port` to the proxy, then `tls.connect({ socket, servername })` over the tunnel and a GET inside it. The proxy's allowlist and `remote_resolves_private` checks therefore apply to the poll exactly as to browser traffic
  rejected: direct `node:http`/`node:https` GET to `ready.url` — skips the proxy's DNS check, so a listed remote whose name resolves to a private address would be polled (fails "fits the CLAUDE.md stack" pattern: every connection to a target goes through the guard)
  rejected: a Playwright `APIRequestContext` — needs a browser launch before the poll, and bypasses `context.route` (`steps.mjs` header: "Playwright's APIRequestContext … bypasses context.route")
  evidence: `proxy.mjs` header ("every connection it makes … arrives here and is checked by ORIGIN before any byte leaves"; "HTTPS and WSS are tunnelled (CONNECT host:port)"); `grep -rn "fetch(\|http.get\|http.request" selvedge/lib` hits only browser-side or Playwright calls (`steps.mjs` `pageFetch`, `route-guard.mjs`'s in-page fetch shim and `route.fetch(`), a comment in `plan-steps.mjs`, and the proxy's own upstream `http.request({` — none can poll before a browser launches, so there is no Node-side client to reuse
  revisit when: the proxy gains a programmatic request API, or a ready check needs a client certificate
  status: confirmed (owner answered `Keep guard proxy`, 2026-12-16: "Add the CONNECT+TLS path for https.")

## Acceptance Criteria

**Part A — `read_only`**
- [ ] AC1: Given `"read_only": true` in `selvedge.json`, when a plan's action (a click, a form submit, a `request` step) makes the browser send POST, PUT, PATCH or DELETE (or any method other than GET, HEAD, OPTIONS) to any listed origin, localhost included, then it is refused before it reaches the app — on a plain-HTTP origin by both guard layers, each on its own; on an https origin by the route layer alone, since a CONNECT tunnel hides the method from the proxy (as for `remote_mutation_refused` today) — (proxy: 403 `X-Selvedge-Blocked: read_only_mutation_refused`, record `layer: 'proxy'` — a browser arm with the route layer off, `routeLayer: false`, shows a localhost form POST still produces this proxy record and the app records nothing; route: aborted, record `layer: 'route'`), and the criterion ends BLOCKED `read_only_mutation_refused`, and stderr names the method and the origin (`<id>: read_only_mutation_refused: POST http://localhost:<port> …`). `failed_step` rule (execute.mjs): `guard.blocks` is checked for a new `read_only_mutation_refused` record after EVERY step; after the loop, execute.mjs first waits for the network to go quiet (the existing `waitStable` / its in-flight request tracker, bounded by `STABLE_TIMEOUT_MS`), then checks once more before `end(CRITERION_OUTCOMES.completed)`; a record found after step `i` ends the criterion at `i` and stops it; a record found only after the loop ends it at `lastAction` (the criterion's last action step). A browser arm pins the late case: a click (the last step) whose page `fetch` POST starts after a fixed 200 ms timer — shorter than the quiet wait — ends BLOCKED, never COMPLETED. Documented limit (README + this AC): a POST the page starts after that quiet wait has ended is not seen by the criterion's outcome (the guard still refuses it).
- [ ] AC2: Given `"read_only": true`, GET, HEAD and OPTIONS to a listed origin still pass; a redirect hop that keeps a refused method is refused (under `read_only` the first hop of any non-read request is already refused, so no 307/308 hop that keeps it is ever sent — a test pins that a form POST answered 307 records zero requests at the server), matching how `remote_mutation_refused` treats redirect hops.
- [ ] AC3: Given `read_only` absent (or `false`), behaviour is exactly today's: every existing `test-proxy.sh`, `test-route-guard.sh`, `test-request-step.sh` and `test-run.sh` arm passes unchanged, and a local POST is still allowed.
- [ ] AC4: Given `selvedge env init` writes a new `selvedge.json`, then it writes `"read_only": true` unless the user answered that the app's data is disposable — a TTY prompt `Is this app's data disposable (safe for checks to change)? [y/N]` (only `y`/`yes` counts), or the boolean flag `--data-disposable` for non-interactive use; with no TTY and no flag it writes `"read_only": true`. The disposable answer (or flag) OMITS the `read_only` key entirely (today's file shape, matching the requirement's Validation 1 "the disposable answer omits it").
- [ ] AC5: Given `"read_only": true`, `selvedge env hook seed` and `selvedge env hook reset` are refused BLOCKED `env_hooks_read_only` (exit 2, the hook does not run, even when approved), and `selvedge run` therefore makes every criterion BLOCKED `env_hooks_read_only` with nothing launched (run.mjs's existing `BLOCKED_LINE` relay). `auth_setup` is unaffected.
- [ ] AC6: `selvedge doctor` prints exactly one line for the read-only state: `ok read-only (on: only GET, HEAD and OPTIONS reach the app)` / `ok read-only (off: the app's data may be changed)` / `ok read-only (no valid selvedge.json yet)`.

**Part B — `ready`**
- [ ] AC7: Given `"ready": {"url": "http://localhost:3001/health/ready", "status": 200, "timeout_s": 60}`, when `selvedge run` starts, then after the hooks and before the sign-in check and the first browser launch it polls that URL (GET, through the guard proxy, at most once every 5 s) and goes on once the status matches; `status` defaults to 200 and `timeout_s` to 60 when omitted.
- [ ] AC8: Given the URL never answers with the status before `timeout_s`, then every criterion is BLOCKED `target_not_ready`, no browser launches (the stub-Playwright launch count is 0), evidence and verdict.json are written as for every other run-wide block, and stderr names the last status (or `no answer`) and the first 300 characters of the body, redacted with `redactValue` (`comment-render.mjs`) using the config's `comment.redact` — the same redaction read values get.
- [ ] AC9: Given `ready.url` on an origin not in `origins` (or not an http(s) URL), then the config is refused `config_schema_violation` naming the URL; `status` must be an integer 100–599 and `timeout_s` a number ≥ 1, else `config_schema_violation`.
- [ ] AC10: Given `ready` absent, behaviour is exactly today's (no poll, no new stderr line).
- [ ] AC11: Given `selvedge env init` and the app running on the chosen port, then it tries `/health`, `/healthz`, `/ready`, `/health/ready`, `/api/health` in that order (one GET each, through `ready.mjs`'s probe) and, on a TTY, offers the first that answers 2xx (`Use <url> as the ready check? [Y/n]`); confirm writes `"ready": {"url": <url>, "status": <that status>, "timeout_s": 60}`, skip writes no `ready`. Without a TTY no `ready` key is written and the found URL is printed as a note; none answering writes nothing.

**Both**
- [ ] AC12: Both keys are normalized in `validateConfig`, so every command that takes `--base` reads them from `<base>:selvedge.json` and never from the working tree — pinned by a test where the working tree says `"read_only": false` and the base says `true`, and `selvedge env hook seed --base <ref>` is BLOCKED `env_hooks_read_only` (and `loadConfig({ base })` returns the base's `ready`).
- [ ] AC13: The README's BLOCKED reasons table lists `read_only_mutation_refused`, `env_hooks_read_only` and `target_not_ready` (one row each; `test-env.sh`'s README-sync arm stays green), and the `selvedge.json` section documents both keys.
- [ ] AC14: Selvedge releases on its own as `0.14.0`: `selvedge/.claude-plugin/plugin.json` `version`, the `selvedge` entry in `.claude-plugin/marketplace.json` and a new top `## 0.14.0 — <date>` heading in `selvedge/CHANGELOG.md` change together (no `changelog.d/` fragment); `bash selvedge/tests/run.sh` passes.
- [ ] AC15 (Validation 2, running system): with the sample app (`selvedge sample-app --port <N>`) stopped, `selvedge run` on a frozen plan whose `selvedge.json` has `"ready": {"url": "http://localhost:<N>/api/price", "timeout_s": 5}` prints `BLOCKED target_not_ready`; started, the same plan (a fresh frozen copy) runs past the check. Then a committed evidence file `selvedge/docs/evidence/read-only-and-ready.md` contains both fenced outputs under the column-0 line `Verdict: PASS for 2026-11-23-100810-selvedge-read-only-mode-and-ready-check Validation 2`, and the PR body links to it.

## House Rules

> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

(Applies here: the README and CHANGELOG must not restate the count of REASONS; the version lives in `plugin.json` and is mirrored only where the release rule requires — marketplace entry and the CHANGELOG heading.)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| config | `selvedge/schemas/selvedge-config.schema.json` (76), `selvedge/lib/env-config.mjs` (419) | — | HIGH |
| guard | `selvedge/lib/runner/proxy.mjs` (473), `selvedge/lib/runner/route-guard.mjs` (403), `selvedge/lib/runner/steps.mjs` (439), `selvedge/lib/runner/execute.mjs` (355) | — | HIGH |
| ready | `selvedge/lib/runner/run.mjs` (554 — one ~10-line call in `claimedRun`'s run-wide block sequence, the single place that orders those steps; the poll itself lives in the new module) | `selvedge/lib/runner/ready.mjs` | HIGH |
| env / doctor | `selvedge/lib/env.mjs` (343), `selvedge/lib/doctor.mjs` (146), `selvedge/lib/comment-render.mjs` (286) | — | HIGH |
| tests | `selvedge/tests/test-proxy.sh` (115), `selvedge/tests/test-route-guard.sh` (267), `selvedge/tests/test-env.sh` (427), `selvedge/tests/test-run.sh` (631 — two no-browser arms beside its existing run-wide-block arms, which share its stub-Playwright launch counter), `selvedge/tests/test-doctor.sh` (199), `selvedge/tests/fixtures/proxy-driver.mjs` (267) | `selvedge/tests/test-ready.sh`, `selvedge/tests/fixtures/read-only-driver.mjs` (the browser arms for `read_only`; `guard-driver.mjs` is 624 lines, so they get their own driver, run from `test-route-guard.sh`) | HIGH |
| docs / release | `selvedge/README.md` (1192 — the single reasons table the README-sync arm reads, and the `selvedge.json` section), `selvedge/CHANGELOG.md` (527 — release history, top-insert only), `selvedge/.claude-plugin/plugin.json` (17), `.claude-plugin/marketplace.json` | `selvedge/docs/evidence/read-only-and-ready.md` | HIGH |

> **Validator-owned surfaces:** `selvedge/tests/test-env.sh`'s README-sync arm (README reasons table ⇔ `REASONS`), its schema ⇔ `CONFIG_KEYS` arm, and `selvedge/tests/run.sh`'s version ⇔ CHANGELOG-heading check; root `scripts/validate-version.sh` (plugin.json ⇔ marketplace). All are in the map above.

**One home per new responsibility:** the read-only method check → each guard layer's own `checkRequest`/handler (the layers deliberately keep independent copies, `proxy.mjs`: "route-guard.mjs keeps its own copy on purpose"); the ready poll + health-path probe → CREATE `lib/runner/ready.mjs` (exports `pollReady`, `probeHealthPaths`, `READY_POLL_INTERVAL_MS`, `READY_BODY_EXCERPT`, `HEALTH_PATHS`; it derives protocol, host and port from `env-config.mjs`'s `parseOrigin` — the one origin parser — and never parses an origin itself); config parsing → `env-config.mjs` (the one validator); hook refusal → `env.mjs` `cmdHook` (where `env_hooks_remote_origin` already lives); criterion BLOCKED on a guard read-only refusal → `execute.mjs` (the one place a criterion's outcome is decided).

**Total estimated files:** 20 modify + 4 create

## Scope widening

Paths this brief needs that are not in the source requirement's `## Touches`:
- `selvedge/lib/runner/execute.mjs` — AC1: a click/submit refused under `read_only` must end the criterion BLOCKED; today a guard refusal outside a `request`/`wait_response` step only logs to stderr
- `selvedge/lib/runner/steps.mjs` — `GUARD_REASONS` is the closed list a `request` step's refusal is matched against
- `selvedge/lib/comment-render.mjs` — `UNBLOCK_HINTS` names an unblock hint per BLOCKED reason
- `selvedge/lib/runner/ready.mjs` (create) — the ready poll module (Design decisions)
- `selvedge/tests/test-ready.sh` (create), `selvedge/tests/fixtures/read-only-driver.mjs` (create), `selvedge/tests/fixtures/proxy-driver.mjs` — test homes
- `selvedge/docs/evidence/read-only-and-ready.md` (create) — Validation 2 evidence file
- selvedge/tests/fixtures/proxy-driver.mjs
- selvedge/tests/fixtures/read-only-driver.mjs
- accepted: LP-SCOPE 2026-12-16

## Touched-file invariants

> Grounded at base `7c6d331796b6a6e1cb234e80e7c2f0b7acbd33fb`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`selvedge/lib/env-config.mjs`** — keep: the closed reason list, every emitter imports from it (`export const REASONS = Object.freeze({`; header comment `// The closed reason list. Every emitter imports a value from here`); keep `REASONS` frozen with key === value (`Object.isFrozen(E.REASONS) && okSet && okVals`, pinned in `test-env.sh`); keep the "schema is a real second copy" contract (`selvedge/tests/test-env.sh asserts the two are equal`) — add `read_only` and `ready` to `CONFIG_KEYS` and a new `READY_KEYS = ['url', 'status', 'timeout_s']`; reuse: `isOriginAllowed` for the `ready.url` origin check, exactly as `normalizeAuth` does for `signed_in_check.url` (`is not on an origin selvedge.json lists`); keep: normalized config stays frozen (`validateConfig`'s returned object holding `schema_version: 1,`) and an absent key normalizes to today's value (`read_only: false`, `ready: null`).
- **`selvedge/schemas/selvedge-config.schema.json`** — keep `"additionalProperties": false` at top level and on every object; mirror: property names equal `CONFIG_KEYS` (`eq(Object.keys(s.properties), E.CONFIG_KEYS)`) and the new `ready` object's property names equal `READY_KEYS` (add that check beside the `auth` one in `test-env.sh`).
- **`selvedge/lib/runner/proxy.mjs`** — keep: decisions made before any lookup or dial (`decided before any DNS lookup`; tests assert `a.lookups === 0`); keep its OWN method set (`const SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);`) — the read-only check goes right after the allowlist check and before the `remote_mutation_refused` check in BOTH the plain-HTTP handler and the upgrade handler; keep: no env var read (header `Reads no environment variable`; pinned by `test-proxy.sh`'s `grep -c 'process\.env'`) and no string-literal reason (pinned by the `grep -cE` in `test-proxy.sh`); keep the refusal shape (`const record = Object.freeze({ reason, origin: target.origin, host: hostOf(target), layer: 'proxy', ...extra });`, 403 + `BLOCKED_HEADER`). A CONNECT tunnel still hides the method — the route layer covers https (header `A CONNECT tunnel hides the`).
- **`selvedge/lib/runner/route-guard.mjs`** — keep its own `SAFE_METHODS` (`proxy.mjs keeps its own; the layers are independent`); extend `checkRequest` with the read-only refusal after the `host_not_allowed` branch and before the `remote_mutation_refused` branch; keep `needsRedirectCheck` unchanged (under `read_only` no non-read request is allowed, so the follow path never runs); keep: never imports playwright (pinned `route-guard.mjs never imports playwright`) and no string-literal reason (pinned `grep -cE` in `test-route-guard.sh`).
- **`selvedge/lib/runner/steps.mjs`** — mirror: `GUARD_REASONS` (`export const GUARD_REASONS = Object.freeze([`) must name `REASONS.read_only_mutation_refused`, or a refused `request` step reads as `step_failed`; consumer `action-responses.mjs` imports the same list (`import { GUARD_REASONS, GuardRefusal`).
- **`selvedge/lib/runner/execute.mjs`** — keep: the guard context is always closed (`await guard.close();` in `finally`) and the end-state screenshot is still taken; keep the existing per-criterion stderr summary (`the guard refused ${guard.blocks.length} request(s)`); a `GuardRefusal` from a request step already yields `end(CRITERION_OUTCOMES.blocked, e.reason, i)`; reuse the loop's own action index (`let lastAction = -1;`) for a late refusal. The new rule (AC1: check `guard.blocks` for a new `read_only_mutation_refused` record after every step and once more before `if (result === null) result = end(CRITERION_OUTCOMES.completed);`; after step `i` ⇒ BLOCKED at `i` and stop; only after the loop ⇒ BLOCKED at `lastAction`) must not change any outcome when no such record exists.
- **`selvedge/tests/fixtures/proxy-driver.mjs`** — keep: no browser, never run by `run.sh` directly (`Not named test-*, so selvedge/tests/run.sh never runs it directly.`); every arm starts its own proxy and closes it, and injects a counting lookup (`every arm injects a COUNTING \`lookup\``); new `read_only` arms are added beside the remote-mutation ones (`results.ac19 = {};`) and record `lookups` so `test-proxy.sh` can assert a local refusal makes no lookup.
- **`selvedge/tests/test-proxy.sh` / `selvedge/tests/test-route-guard.sh`** — keep the static arms and widen their reason alternations with `read_only_mutation_refused` (`n="$(grep -cE "['\"\`](host_not_allowed|remote_resolves_private|remote_mutation_refused|proxy_unavailable)['\"\`]" "$PROXY")"`); `test-route-guard.sh` runs drivers through `run_driver()` and its browser arms are skipped without the Playwright cache — the new `read-only-driver.mjs` is run the same way (`if run_driver nobrowser "$TMP/logs-nb" "$NB"; then`), and its route-off arm uses the TEST-ONLY switch exactly as `guard-driver.mjs` does (`{ config: onlyA, routeLayer: false }`).
- **`selvedge/tests/test-env.sh`** — keep the REASONS equality arm (`const want = [`), the schema mirror arm (`eq(Object.keys(s.properties), E.CONFIG_KEYS),`) and README sync; add a `READY_KEYS` schema-mirror check beside the auth one; run CLI cases through its own `run()` / `node_eval()` helpers.
- **`selvedge/tests/test-run.sh`** — keep the no-browser contract: the stub Playwright logs each launch and the arms read it (`const launches = () => txt(E.STUB_PW_LOG).split("\n").filter((l) => l === "launch").length;`); the `target_not_ready` arm asserts `launches() === 0` like `check "a <run-dir> that is not a directory: exit 2 (usage); nothing launched"`. A ready app for the go-on arm is a fixture server from `servers.mjs`, with `timeout_s` kept small so the suite does not wait 60 s.
- **`selvedge/lib/runner/run.mjs`** — keep the order and the "every criterion BLOCKED, evidence and verdict.json written, nothing launches" contract of the run-wide blocks (`blockAll = { outcome: CRITERION_OUTCOMES.blocked, reason:`); insert the ready poll after `// 2. the hooks, before any browser` and before `// 2b.`, guarded by `blockAll === null && config.ready && planned.length`; update the header comment's refusal list; keep: `runHooks` relays a hook's own BLOCKED reason when it is in `REASONS` (`Object.values(REASONS).includes(m[1])`) — that relay is how AC5 reaches the run.
- **`selvedge/lib/env.mjs`** — keep: `env init` never overwrites (`openSync(file, 'wx', 0o644)`) and adds the .gitignore line first (`ensureIgnoreLine(dir);`); reuse `readOneLine` and `hasTty()` for both new prompts; the local `parseArgs` takes value flags only, so `--data-disposable` needs `parseCliArgs(args, { values: ['port'], booleans: ['data-disposable'] })` from `env-config.mjs` (`export function parseCliArgs(args, { values = [], booleans = [] } = {})`) — not a second boolean parser; keep `cmdHook`'s order (remote-origin refusal first, `env_hooks_remote_origin`), then the new `env_hooks_read_only` refusal for `seed`/`reset` before the approval check, so no hook text runs.
- **`selvedge/lib/doctor.mjs`** — keep one line per check through `line(r)` (`r.ok ? \`ok ${r.name}`), exit 0 only when every result is ok; the read-only line is informational and always `ok`. Pinned by `test-doctor.sh` (`[ "$nok" -eq 6 ]`, `exactly one line per check` with `= "6"`) — both become 7.
- **`selvedge/lib/comment-render.mjs`** — mirror: `UNBLOCK_HINTS` (`One unblock hint per BLOCKED / NOT_VERIFIABLE reason`) gets one hint per new BLOCKED reason (read-only: `set "read_only": false in selvedge.json only if the app's data is disposable`; `target_not_ready`: `start the app, or fix "ready" in selvedge.json`).
- **`selvedge/README.md`** — pinned by `test-env.sh` README-sync (`every REASONS key has exactly one row in README's reasons table`): rows use the `| \`<reason>\` | BLOCKED | …` form.
- **`selvedge/CHANGELOG.md` / `plugin.json` / `.claude-plugin/marketplace.json`** — keep: selvedge releases on its own (`never through the repository's \`changelog.d/\` fragments`); `run.sh` checks the first `## <X.Y.Z> — <YYYY-MM-DD>` heading equals `plugin.json`'s version; do not edit the marketplace `description`.

## Closed enumerations touched

> Sibling grep at base `7c6d331`: `grep -rn "remote_mutation_refused" selvedge loomwright scripts .claude-plugin` → 30 hits in 14 files; `grep -rn "env_hooks_remote_origin" selvedge` → hits in `env-config.mjs`, `env.mjs`, `auth.mjs`, `comment-render.mjs`, `README.md`, `test-env.sh`, `test-auth.sh`.

- **`read_only_mutation_refused`** (sibling: `remote_mutation_refused`) — must be named in:
  - `selvedge/lib/env-config.mjs` — `REASONS` (`remote_mutation_refused: 'remote_mutation_refused',`) — extend.
  - `selvedge/tests/test-env.sh` — the `const want = [` list of every reason — extend.
  - `selvedge/lib/runner/steps.mjs` — `GUARD_REASONS` — extend.
  - `selvedge/lib/comment-render.mjs` — `UNBLOCK_HINTS` — extend.
  - `selvedge/README.md` — reasons table row `| \`remote_mutation_refused\` | BLOCKED |` — extend.
  - `selvedge/tests/test-proxy.sh` / `test-route-guard.sh` — the no-string-literal `grep -cE "['\"\`](host_not_allowed|…)` alternations — extend with the new reason.
  - `selvedge/lib/runner/execute.mjs` header (`refused by a guard layer (its reason: host_not_allowed, remote_mutation_refused,`) — prose list ending `...` — no change required (open list).
  - `selvedge/CHANGELOG.md:151`, `selvedge/tests/test-request-step.sh`, `selvedge/tests/fixtures/{request,guard}-driver.mjs` — history / existing arms — no change: not closed lists.
- **`env_hooks_read_only`** (sibling: `env_hooks_remote_origin`) — `REASONS`, `test-env.sh` `want`, `UNBLOCK_HINTS`, README table — extend; `auth.mjs` — no change (auth_setup is not refused).
- **`target_not_ready`** (sibling: `needs_auth`) — `REASONS`, `test-env.sh` `want`, `UNBLOCK_HINTS`, README table — extend; not a guard reason, so not `GUARD_REASONS`.
- **`read_only`, `ready`** (sibling config key: `allow_remote_mutation`) — `CONFIG_KEYS`, schema `properties`, `env check` output — extend `CONFIG_KEYS` and schema; `env check` — no change required (not a closed list; optional).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `selvedge/tests/test-proxy.sh` — read_only local POST is 403 `read_only_mutation_refused` | delete `refuseHttp(res, block(REASONS.read_only_mutation_refused, target, { method: req.method }));` in `selvedge/lib/runner/proxy.mjs` |
| `selvedge/tests/test-route-guard.sh` — `checkRequest` under read_only refuses a local POST | flip `config.read_only === true` → `config.read_only === 'never'` in `selvedge/lib/runner/route-guard.mjs` |
| `selvedge/tests/test-route-guard.sh` — read_only key absent: local POST allowed | flip `config.read_only === true` → `config.read_only !== false` in `selvedge/lib/runner/route-guard.mjs` |
| `selvedge/tests/test-route-guard.sh` — read_only (`read-only-driver.mjs` arm): a `request` POST to localhost ends BLOCKED `read_only_mutation_refused` at the request step | flip `REASONS.remote_mutation_refused, REASONS.read_only_mutation_refused` → `REASONS.remote_mutation_refused` in `selvedge/lib/runner/steps.mjs` (the worker appends the new reason right after `REASONS.remote_mutation_refused` on the one-line `GUARD_REASONS`) |
| `selvedge/tests/test-route-guard.sh` — click arm: a click-submitted form POST ends the criterion BLOCKED `read_only_mutation_refused` at that step | flip `READ_ONLY_REFUSAL = REASONS.read_only_mutation_refused` → `READ_ONLY_REFUSAL = REASONS.remote_mutation_refused` in `selvedge/lib/runner/execute.mjs` |
| `selvedge/tests/test-route-guard.sh` — late click arm: the refusal lands after the last step returned; the criterion is BLOCKED at `lastAction`, never COMPLETED | delete `if (result === null) result = readOnlyEnd(lastAction);` in `selvedge/lib/runner/execute.mjs` |
| `selvedge/tests/test-route-guard.sh` — route-off arm: a localhost form POST under read_only yields a `layer: 'proxy'` record, the app records nothing | delete `refuseHttp(res, block(REASONS.read_only_mutation_refused, target, { method: req.method }));` in `selvedge/lib/runner/proxy.mjs` |
| `selvedge/tests/test-route-guard.sh` — AC2: a form POST answered 307 under read_only: the app records zero requests | flip `config.read_only === true` → `config.read_only === 'never'` in `selvedge/lib/runner/route-guard.mjs` |
| `selvedge/tests/test-proxy.sh` — read_only Upgrade sent with POST to localhost: 403 `read_only_mutation_refused` | delete `refuseRaw(clientSocket, block(REASONS.read_only_mutation_refused, target, { method: req.method }));` in `selvedge/lib/runner/proxy.mjs` |
| `selvedge/tests/test-proxy.sh` — no string-literal reason (alternation now names `read_only_mutation_refused`) | flip `REASONS.read_only_mutation_refused, target, { method: req.method }));` → `'read_only_mutation_refused', target, { method: req.method }));` in `selvedge/lib/runner/proxy.mjs` |
| `selvedge/tests/test-env.sh` — init writes `read_only: true` by default (no TTY, no flag) | delete `if (!disposable) config.read_only = true;` in `selvedge/lib/env.mjs` |
| `selvedge/tests/test-env.sh` — `--data-disposable` omits the key | flip `if (!disposable) config.read_only = true;` → `config.read_only = true;` in `selvedge/lib/env.mjs` |
| `selvedge/tests/test-env.sh` — `REASONS` equality (`want` names the three new reasons) | delete `target_not_ready: 'target_not_ready',` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-env.sh` — schema ⇔ `READY_KEYS` mirror | flip `export const READY_KEYS = Object.freeze(['url', 'status', 'timeout_s']);` → `export const READY_KEYS = Object.freeze(['url', 'status']);` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-env.sh` — `ready.status` 600 is `config_schema_violation` | flip `ready.status > 599` → `ready.status > 999` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-env.sh` — `ready.timeout_s` 0 is `config_schema_violation` | flip `ready.timeout_s < 1` → `ready.timeout_s < 0` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-env.sh` — AC12: base says read_only, working tree does not: `env hook seed --base` is BLOCKED `env_hooks_read_only` | flip `read_only: cfg.read_only === true,` → `read_only: false,` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-ready.sh` — `probeHealthPaths` tries `/health` first and offers the first 2xx | flip `'/health', '/healthz'` → `'/healthz', '/health'` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-env.sh` — init without a TTY writes no `ready` and prints the found URL as a note | delete `out(\`note: ${found.url} answered ${found.status}; add it as "ready" in selvedge.json to check it before each run\`);` in `selvedge/lib/env.mjs` |
| `selvedge/tests/test-ready.sh` — the excerpt is redacted (an email in the body prints `[redacted]`) | flip `const red = redactValue(body, redact);` → `const red = body;` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-ready.sh` — https poll through CONNECT + TLS reaches a local self-signed server (CA passed programmatically) | delete `const secure = tls.connect({ socket, servername: target.hostname, ca });` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-route-guard.sh` — AC2: under read_only, GET, HEAD and OPTIONS to localhost are allowed by `checkRequest` | flip `config.read_only === true && !SAFE_METHODS.has(` → `config.read_only === true && !SAFE_METHODS.has('NONE') && !SAFE_METHODS.has(` in `selvedge/lib/runner/route-guard.mjs` |
| `selvedge/tests/test-run.sh` — a ready app (fixture server answering 200): the run goes on and launches | flip `if (status === want) return { ready: true` → `if (status === -1) return { ready: true` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-env.sh` — AC12: `loadConfig({ base })` returns the base's `ready` | flip `ready: normalizeReady(cfg, origins),` → `ready: null,` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-run.sh` — AC10: `ready` absent: no poll, no `ready` stderr line | flip `blockAll === null && config.ready && planned.length` → `blockAll === null && planned.length` in `selvedge/lib/runner/run.mjs` |
| `selvedge/tests/test-route-guard.sh` — late click arm waits for the network to go quiet before the post-loop check | delete `await waitStable(page, tracker); // before the post-loop read-only check` in `selvedge/lib/runner/execute.mjs` |
| `selvedge/tests/test-doctor.sh` — read-only line texts (`on` / `off` / `no valid selvedge.json yet`) | flip `'on: only GET, HEAD and OPTIONS reach the app'` → `'on'` in `selvedge/lib/doctor.mjs` |
| `selvedge/tests/test-env.sh` — hook seed under read_only is BLOCKED `env_hooks_read_only` | delete `return blocked(REASONS.env_hooks_read_only,` in `selvedge/lib/env.mjs` |
| `selvedge/tests/test-env.sh` — `ready.url` off-origin is `config_schema_violation` | delete `if (!isOriginAllowed({ origins }, ready.url))` in `selvedge/lib/env-config.mjs` |
| `selvedge/tests/test-run.sh` — down app: every criterion BLOCKED `target_not_ready`, `launches() === 0` | delete `blockAll = { outcome: CRITERION_OUTCOMES.blocked, reason: REASONS.target_not_ready };` in `selvedge/lib/runner/run.mjs` |
| `selvedge/tests/test-ready.sh` — body excerpt capped at 300 chars and redacted | flip `READY_BODY_EXCERPT = 300` → `READY_BODY_EXCERPT = 3000` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-ready.sh` — poll interval floor | flip `READY_POLL_INTERVAL_MS = 5000` → `READY_POLL_INTERVAL_MS = 50` in `selvedge/lib/runner/ready.mjs` |
| `selvedge/tests/test-doctor.sh` — seven ok lines | delete `results.push(checkReadOnly(cfg.loaded));` in `selvedge/lib/doctor.mjs` |

(Literal names in mutations are the names the worker is asked to use; a worker choosing a different literal updates the row in its hand-back.)

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Selvedge `read_only` + `ready` keys, guard, run, init, doctor, docs, release 0.14.0 | all | 20 modify, 4 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "selvedge/lib/env-config.mjs", name: "read_only_mutation_refused"}
  - {kind: "symbol", path: "selvedge/lib/env-config.mjs", name: "env_hooks_read_only"}
  - {kind: "symbol", path: "selvedge/lib/env-config.mjs", name: "target_not_ready"}
  - {kind: "symbol", path: "selvedge/lib/env-config.mjs", name: "READY_KEYS"}
  - {kind: "symbol", path: "selvedge/schemas/selvedge-config.schema.json", name: "read_only"}
  - {kind: "symbol", path: "selvedge/schemas/selvedge-config.schema.json", name: "ready"}
  - {kind: "file", path: "selvedge/lib/runner/ready.mjs"}
  - {kind: "symbol", path: "selvedge/lib/runner/ready.mjs", name: "pollReady"}
  - {kind: "symbol", path: "selvedge/lib/runner/ready.mjs", name: "probeHealthPaths"}
  - {kind: "symbol", path: "selvedge/lib/runner/run.mjs", name: "target_not_ready"}
  - {kind: "symbol", path: "selvedge/lib/env.mjs", name: "data-disposable"}
  - {kind: "file", path: "selvedge/tests/test-ready.sh"}
  - {kind: "file", path: "selvedge/tests/fixtures/read-only-driver.mjs"}
  - {kind: "file", path: "selvedge/docs/evidence/read-only-and-ready.md"}
  - {kind: "symbol", path: "selvedge/README.md", name: "read_only_mutation_refused"}
  - {kind: "symbol", path: "selvedge/CHANGELOG.md", name: "## 0.14.0"}
requires: []
lanes:
  - "selvedge/schemas/selvedge-config.schema.json"
  - "selvedge/lib/env-config.mjs"
  - "selvedge/lib/env.mjs"
  - "selvedge/lib/doctor.mjs"
  - "selvedge/lib/comment-render.mjs"
  - "selvedge/lib/runner/proxy.mjs"
  - "selvedge/lib/runner/route-guard.mjs"
  - "selvedge/lib/runner/steps.mjs"
  - "selvedge/lib/runner/execute.mjs"
  - "selvedge/lib/runner/run.mjs"
  - "selvedge/lib/runner/ready.mjs"
  - "selvedge/tests/test-proxy.sh"
  - "selvedge/tests/test-route-guard.sh"
  - "selvedge/tests/test-env.sh"
  - "selvedge/tests/test-run.sh"
  - "selvedge/tests/test-doctor.sh"
  - "selvedge/tests/test-ready.sh"
  - "selvedge/tests/fixtures/proxy-driver.mjs"
  - "selvedge/tests/fixtures/read-only-driver.mjs"
  - "selvedge/README.md"
  - "selvedge/CHANGELOG.md"
  - "selvedge/docs/evidence/read-only-and-ready.md"
  - "selvedge/.claude-plugin/plugin.json"
  - ".claude-plugin/marketplace.json"
external_requires:
  - "Node.js >= 18 (node:http, node:net, node:tls)"
  - "the suite's pinned Playwright + Chromium cache for the browser arms (skipped locally when absent; required under CI)"
```

## Context Pack

### Pack 1
- check: bash selvedge/tests/run.sh
- selvedge/lib/env-config.mjs:16-65 — `REASONS`, the closed list the three new reasons join
- selvedge/lib/env-config.mjs:64-75 — `CONFIG_KEYS` and nested key sets mirrored by the schema test
- selvedge/lib/env-config.mjs:291-306 — `normalizeAuth`: the origin-check pattern `ready.url` copies
- selvedge/lib/env-config.mjs:314-350 — `validateConfig`, where both keys are normalized
- selvedge/lib/runner/proxy.mjs:267-300 — plain-HTTP handler: allowlist then `remote_mutation_refused`; read-only check goes between
- selvedge/lib/runner/proxy.mjs:376-400 — upgrade handler, same two checks
- selvedge/lib/runner/route-guard.mjs:194-214 — `checkRequest`, the route layer's decision
- selvedge/lib/runner/steps.mjs:105-106 — `GUARD_REASONS`
- selvedge/lib/runner/execute.mjs:200-355 — the step loop and the post-loop `end(completed)` where a read-only refusal must end the criterion
- selvedge/lib/runner/run.mjs:319-372 — `claimedRun`'s run-wide blocks (hooks → ready → sign-in)
- selvedge/lib/env.mjs:172-226 — `cmdInit` (port, prompt, write)
- selvedge/lib/env.mjs:270-300 — `cmdHook` (remote-origin refusal, approval)
- selvedge/lib/doctor.mjs:122-142 — `line()` and `main`'s result list
- selvedge/lib/comment-render.mjs:42-64 — `UNBLOCK_HINTS`; `redactValue` at 105-113
- selvedge/tests/test-env.sh:93-116 — REASONS `want` list and README sync
- selvedge/tests/test-doctor.sh:82-95 — the six-line pins
- selvedge/README.md:1070-1119 — BLOCKED and config reasons table

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): scope is ~23 files for one worker | MEDIUM | Each change is small and shares one config shape; follow the Context Pack order (config → guard → execute → ready/run → env/doctor → docs → release) and run `bash selvedge/tests/run.sh` after each group |
| Feasibility (Phase 2.5): files outside the requirement's Touches | MEDIUM | Listed in `## Scope widening` (pending coordinator); none is outside `selvedge/` except the marketplace entry already in Touches |
| `read_only: true` default for new configs confuses a user whose criterion needs a write | MEDIUM | The BLOCKED line, the `UNBLOCK_HINTS` entry and the README row all name the key to change; `env init` asks the question up front |
| Ready URL rate-limited | LOW | Poll interval fixed at ≥ 5 s (`READY_POLL_INTERVAL_MS`, pinned); one GET per poll |
| https ready poll through CONNECT + TLS: certificate errors on a self-signed local https app | MEDIUM | Treat a TLS error as "no answer" with the error's first line in the excerpt; do not disable verification silently. Test with a local self-signed server where the test passes `ca` programmatically (no env var, like `proxy.mjs`'s `lookup`) |
| A click-triggered refused POST changes outcome of an existing criterion | MEDIUM | The execute rule fires only on a `read_only_mutation_refused` record, which can exist only when `read_only` is true; AC3 pins key-absent behaviour unchanged |
| Ready poll in the wrong place in the run order | LOW | Ready goes after the hooks, because a reset hook may restart the app, and before the sign-in check (step 2c in run.mjs), because that launches a browser (Touched-file invariants, run.mjs) |
| Another lane in this `--parallel` wave also releases selvedge, so both claim `0.14.0` and conflict on `plugin.json`, the marketplace entry and `CHANGELOG.md` | MEDIUM | The coordinator checks at wave-build that no other lane touches `selvedge/.claude-plugin/plugin.json`; if one does, renumber one release then (checked at planning time: no other live lane's item names selvedge) |
| A click-triggered POST refused after the click step returned (during a later step, or after the last step) gets a wrong `failed_step` or leaves the criterion COMPLETED | MEDIUM | AC1's rule: check `guard.blocks` after every step and once more before `end(completed)`; a late record ends at `lastAction`. Pinned by the late-click browser arm |
| The read-only `request`-step arm could drift into `test-request-step.sh`, a file outside the map | LOW | Its home is `read-only-driver.mjs` (run from `test-route-guard.sh`), with the other read-only browser arms; `test-request-step.sh` stays unchanged (AC3) |
| Browser arms skipped locally when the Playwright cache is absent | LOW | CI's `static` job runs `selvedge/tests/run.sh` with the download required; check the PR's CI result for the browser arms |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-16-selvedge-read-only-and-ready.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-16T11:21:27Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1215
- **Branch:** feature/selvedge-read-only-and-ready
- **Files changed:** 24
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 4
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Selvedge 0.14.0 adds `read_only` (both guard layers refuse non-read methods on every origin; seed/reset hooks BLOCKED env_hooks_read_only) and `ready` (health poll through the guard proxy before any launch; target_not_ready). Three heal rounds fixed 5 findings (TLS verification env bypass, proxy-refused 403 read as ready, read_only doc over-claim, truncate-before-redact at the 300-char cut and at the 64 KiB read cap). The final-fix verification passed the fix itself but raised 4 new MEDIUM findings (redaction over-claim when patterns overlap, in README and CHANGELOG; ~3.5 s email-pattern backtracking on a 64 KiB body; 2 untested readBody branches), left for a human and posted on the PR.

## Not verified
- **/selvedge:verify adapter flow with read_only/ready** — needs the planner and a Claude session; only the CLI run path was exercised (subtask 1)
- **PR comment rendering of the three new UNBLOCK_HINTS** — no test pins hint coverage and test-comment.sh is outside this lane (subtask 1)
