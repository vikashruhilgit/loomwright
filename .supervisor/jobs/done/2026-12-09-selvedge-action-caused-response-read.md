# Supervisor Job: Selvedge reads the HTTP response that a click or form submit caused

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-09-005520/L3
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-11-23-100810-selvedge-reads-the-response-an-action-caused.md
- **Base commit:** 1166b0773a4db1bdb70d8281cdcdff6598f3be4b

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Selvedge is plain Node ESM and resolves Playwright at run time. Page `request`/`response` events are already used: `execute.mjs` `trackRequests` subscribes to `page.on('request', …)`. |
| 2 | Dependency Availability | GO | No new dependency. Playwright's `Response` gives `status()`, `text()` and `headerValues('set-cookie')`. |
| 3 | Architecture Fit | CAUTION | The requirement's premise is stale. Since it was written, 0.11.0 shipped a plan `request` step with `response_*` and `cookie_attribute` reads of its reply, which the requirement's own non-goal ruled out. The 0.11.0 tuning report has `side_effect_not_observable` at 1/72, and the 0.12.1 held-out gate is met (abstention 25/235, `side_effect_not_observable` 9). The owner decided on 2026-12-09 (LP-CLARIFY) to build it anyway: reuse the existing `response_*` reads and evidence rules rather than adding parallel ones, and restate Validation 2 so it is not already met before the change. |
| 4 | Scope vs Supervisor Capability | CAUTION | About 20 modified and 2 new files across engine, snapshot, prompt and release work, past the context bound. Split into 3 sequential subtasks (`context-bound`). |
| 5 | Hard Blockers | CAUTION | Validation 2 is a live tuning-set eval (eval targets plus about 4.5M planner tokens). It can fail on environment (`browser_unavailable`, `target_unavailable`) rather than on code. Three needed paths fall outside the requirement's Touches (`## Scope widening`). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add a `wait_response` plan step that catches the HTTP response a preceding click or submit set off, so the existing `response_*` reads and a new `response_set_cookie:<name>` read judge it. Also make `selvedge snapshot` list the requests each prefix action set off.

**Problem Statement:**
A developer checking a PR with Selvedge needs criteria such as "a wrong password gets a 401", "the 11th sign-in gets a 429" or "saving returns the new id" to be judged on the reply that the page's own action caused.
Currently, a plan can only read the reply to a request it sends itself with the `request` step (0.11.0). That reply shows what the server does with a hand-built request. It does not show that the page's form sends that request, or what reply that submission got. The remaining `side_effect_not_observable` cases (9 on the 0.12.1 held-out run) and the setup scout, which needs the app's API calls, both lack this.
Success looks like this: a plan clicks Submit, catches `POST /api/login`, and reads `response_status` 401 as PASS and 200 as FAIL. It never sends a request of its own, and the tuning eval shows no false-PASS rise.

## Design decisions
- decision: where the recorder of action-caused responses lives (shared by `run` and `snapshot`)
  chosen: a new module `selvedge/lib/runner/action-responses.mjs`, built on Playwright's page `request` / `response` events. It is armed once per page, before the first step runs, and tags each request with the index of the last action started before it. `execute.mjs` and `snapshot.mjs` both import it.
  rejected: `page.waitForResponse` armed by looking ahead from the action — partial on blast radius and test cost. It would need lookahead in the step loop, it misses a response that started before the wait call unless the arming is exact, and it cannot give the snapshot a full per-action request list.
  rejected: capture in `lib/runner/proxy.mjs` — no on blast radius and reversibility. The proxy is guard code and sees CONNECT tunnels as opaque bytes for https origins; mixing observation into it widens the security-critical surface.
  rejected: appending the recorder to `lib/runner/steps.mjs` (420 lines) — partial on blast radius. It is a separate concern, and `steps.mjs` would cross the 500-line Module layout threshold.
  evidence: `grep -n "page.on(" selvedge/lib/runner/execute.mjs` → `page.on('request', (r) => pending.add(r));` (the event idiom is already used). `snapshot.mjs` imports `./runner/steps.mjs`, and `execute.mjs` imports `../snapshot.mjs`, so putting the recorder in `execute.mjs` would add an import cycle with snapshot.
  revisit when: Playwright stops emitting `response` for requests that pass through the guard proxy, or a second consumer needs response bodies outside a criterion.
  status: confirmed

## Acceptance Criteria

Step shape (binding for every criterion below): `{"type": "wait_response", "method": "GET"|"POST"|"PUT"|"PATCH"|"DELETE", "url": "<absolute URL; its path may hold * wildcards; its query is ignored>"}`. It waits up to the step's timeout for the first matching response whose request started after the preceding action began. It then sets the criterion's last reply (`state.reply`) to that response, so every existing `response_status` / `response_text` / `response_json…` / `response_header:<name>` read applies unchanged, including the 64 KiB truncation and redaction rules. A caught reply's `headers` map never holds `set-cookie`, `cookie` or `authorization`, so it matches what page code sees from an in-page `fetch` (the plan-steps.mjs comment "Set-Cookie is never readable by page code"). `response_header:set-cookie` on a caught reply therefore reads no value. A `wait_response` is never allowed in a snapshot prefix: `PREFIX_STEP_TYPES` excludes it, and the prefix's `requests` list shows the same thing. A new read `response_set_cookie:<name>` reports, from the caught response's `Set-Cookie` headers, `set` plus the flags present (for example `set; HttpOnly; Secure; SameSite=Lax`), or `not set`, and never the cookie value.

**Happy path**
- [ ] AC1. Given a frozen plan whose criterion clicks Submit, then runs `wait_response` `POST` `<origin>/api/login`, then `read response_status` and `expect equals 401`: when `selvedge run` runs it and the fixture app answers 401, the read value is `401` and the criterion is PASS.
- [ ] AC2. Given the same plan, when the app answers 200, the criterion is FAIL and its evidence shows the expected value and the read value.
- [ ] AC3. Given a criterion that reads one named JSON field after `wait_response` (for example `$.id` → `response_json:/id`), when the response carries it, that value is the read value, redacted in evidence and in the PR comment exactly as other read values are. The test reads the fixture's `response_json:/echo`, which echoes the `{{NAME}}` password the form submitted, and finds only the redaction marker in `evidence.jsonl` and the rendered comment.
- [ ] AC4. Given a criterion that reads `response_set_cookie:<name>` after `wait_response`, when the response set that cookie, the read value reports its presence and its `HttpOnly`, `Secure` and `SameSite` flags, and never its value. In the same criterion, a `response_header:set-cookie` read of the caught reply reads no value. A test greps `evidence.jsonl`, `verdict.json` and the rendered comment for the fixture cookie's value and finds none.
- [ ] AC5. Given `selvedge snapshot` with a prefix that holds actions, the snapshot output carries a `requests` list: one `{step, method, path, status}` per request each prefix action set off. There are no bodies, no headers and no query values, so the planner can name a response it actually saw. A test asserts that a query value and a body field in the fixture request are absent from the output.
- [ ] AC6. `selvedge/prompts/planner.md` tells the planner to use `wait_response` plus a response read for a criterion about a status, a server reply or a cookie that a page action causes, before falling back to `side_effect_not_observable`, with one positive example. `selvedge/agents/verifier.md` names the snapshot's `requests` list.

**Edge cases**
- [ ] AC7. Given a response that arrives before the `wait_response` step itself starts (the fixture answers at once), when the run executes, it is still caught, because the recorder is armed before the action it follows.
- [ ] AC8. Given an action that sets off no matching response within the step's timeout, the criterion is NOT_VERIFIABLE `no_value_read`, never PASS and never BLOCKED: the step records no reply, and a later response read yields no value instead of throwing.
- [ ] AC9. Given several matching responses, the first one whose request started after the action is read, and the step's evidence line says how many matched by the end of the step.
- [ ] AC10. Given a `response_json:` path into a body that is not JSON, the criterion is NOT_VERIFIABLE `no_value_read`, and the evidence names why. The `wait_response` step's evidence record carries `body`: one of `json`, `not_json`, `empty`, `truncated`, classified by `action-responses.mjs` when the response is caught.

**Error scenarios (lint)**
- [ ] AC11. A `wait_response` that does not follow an action step (`isActionStep`) in the same criterion is rejected by `plan --validate` with a named problem, `response_without_action`. A response read that follows neither a `request` nor a `wait_response` keeps `response_without_request`.
- [ ] AC12. A `wait_response` whose `url` names an origin not in `origins` is rejected by the lint (`origin_not_allowed`).
- [ ] AC13b. A snapshot prefix holding a `wait_response` step is rejected `prefix_step_not_allowed` (`tests/test-plan-validate.sh`).
- [ ] AC13. A `wait_response` never sends a request itself. A test shows that the fixture's `/control/hits?path=/api/login` count after a run is the same with and without the `wait_response` step.

**Validation (restated by owner decision, 2026-12-09)**
- [ ] AC14. Static: `bash selvedge/tests/run.sh` passes, with the new cases in `tests/test-plan-validate.sh` (AC11, AC12, AC13b), `tests/test-run.sh` (AC1–AC4, AC7–AC10, AC13) and `tests/test-snapshot.sh` (AC5).
- [ ] AC15. Running system: `node selvedge/eval/harness.mjs run --set tuning` on the new engine version writes a tuning report to `selvedge/eval/results.json`. In that report false-PASS is 0 over the known-FAIL tuning cases, `side_effect_not_observable` is no higher than the latest committed tuning report's count (1 of 72, engine 0.11.0), and at least one tuning criterion was planned with a `wait_response` step. No engine before this change can meet that last condition. The committed evidence file `selvedge/docs/evidence/action-caused-response-read.md` holds the declared line `Verdict: PASS for 2026-11-23-100810-selvedge-reads-the-response-an-action-caused Validation 2` (column 0, outside any fence), followed by the harness's summary output. That output gives the count of planned `wait_response` steps, and the PR body links to the file. If the eval cannot run for an environment reason, the file records the harness's own error line and no `Verdict: PASS` line. Never fabricate a report.

## Scope widening
- selvedge/schemas/verdict.schema.json
- selvedge/lib/runner/action-responses.mjs
- selvedge/docs/evidence/action-caused-response-read.md
- accepted: LP-SCOPE 2026-12-08

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)
- When one surface restates a list, table or enumeration owned by another, the restating copy is updated in the SAME change as its authority, or it is replaced by a pointer to that authority — a second copy that drifts silently is the defect, not the drift.
  - id: process-when-one-surface-restates-a-list-table-or-enumeration-owned-by-another-the-restating-copy-is-updated-in-the-same-change-as-its-authority-or-it-is-replaced-by-a-pointer-to-that-authority-a-second-copy-that-drifts-silently-is-the-defect-not-the-drift
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| engine (subtask 1) | `selvedge/lib/plan-steps.mjs` (455), `selvedge/lib/plan-validate.mjs` (369), `selvedge/schemas/plan.schema.json` (252), `selvedge/schemas/verdict.schema.json` (130), `selvedge/lib/runner/steps.mjs` (420), `selvedge/lib/runner/execute.mjs` (315), `selvedge/lib/runner/evidence.mjs` (300), `selvedge/lib/comment-render.mjs` (281), `selvedge/tests/test-plan-validate.sh` (417), `selvedge/tests/test-run.sh` (422), `selvedge/tests/fixtures/app-server.mjs` (545 — append: the single fixture app every run and snapshot suite shares; the login form and the 401/200 toggle belong beside its existing `/api/login` route), `selvedge/README.md` (1145 — subtask 1 adds only the `response_without_action` bullet to the plan-lint problems list, which its own suite pins) | `selvedge/lib/runner/action-responses.mjs` (the one home of the recorder, its URL matcher and the per-action request list) | HIGH |
| snapshot + planner (subtask 2) | `selvedge/lib/snapshot.mjs` (529 — wiring only: imports the request list from `action-responses.mjs` and adds `requests` beside the existing `replies`), `selvedge/tests/test-snapshot.sh` (499 — append: the suite owns the snapshot harness, the stub and the fixture start-up; a second snapshot suite would duplicate them), `selvedge/prompts/planner.md` (239), `selvedge/agents/verifier.md` (94) | — | HIGH |
| docs + release + validation (subtask 3) | `selvedge/README.md` (1145 — append: the single user doc whose steps, reads and lint-code lists are the enumerations this change extends), `selvedge/CHANGELOG.md` (484 — append-only by format), `selvedge/.claude-plugin/plugin.json` (15), `.claude-plugin/marketplace.json` (137), `selvedge/eval/results.json` (4852 — written by `harness.mjs`, never by hand) | `selvedge/docs/evidence/action-caused-response-read.md` | MEDIUM (eval depends on the live tuning targets) |

`selvedge/lib/verdict.mjs` needs no change: it summarises step lines generically (`steps: stepLines.map((s) => ({ step: s.step, type: s.type, outcome: s.outcome, duration_ms: s.duration_ms }))`) and judges an empty read as `no_value_read`. `snapshot-playwright.mjs` needs no change either: it only resolves Playwright.

## Touched-file invariants

> Grounded at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`selvedge/lib/plan-steps.mjs`** — keep: the single step-type authority `export const STEP_TYPES = Object.freeze([`, with `wait_response` added there and in the per-type field table beside `wait_for: Object.freeze({ required:`. `wait_response` is not an action: `isActionStep` stays `ACTION_TYPES` plus non-GET `request` (`REQUEST_ACTION_METHODS`). `export const PREFIX_STEP_TYPES = Object.freeze(STEP_TYPES.filter((t) => t !== 'read' && t !== 'expect'));` derives from `STEP_TYPES`, so it must also filter out `wait_response` (subtask 1 owns the change). Otherwise `if (prefix && !PREFIX_STEP_TYPES.includes(t))` would silently admit it in a prefix. Reuse: the read-pattern idiom `export const READ_COOKIE_ATTRIBUTE_PATTERN` for the new `response_set_cookie:<name>` pattern; `isResponseRead` must accept it so the `response_without_request` rule covers it. Mirror: `READ_PROPERTIES` / the read patterns ↔ the `property` `anyOf` patterns in `plan.schema.json`, in order. Origin: `validateSteps` runs `if ((t === 'goto' || t === 'request') && typeof step.url === 'string' && !isCodeLike(step.url)) {`. `wait_response` joins the first two checks (selvedge.json, then the plan's `origins`), both emitting `origin_not_allowed`. It does NOT join the `else if (t === 'request' && origin !== onOrigin)` same-page-origin branch: a page action may call another allowed origin. Pinned by: `tests/test-plan-validate.sh` `JSON.stringify(d.step_type.enum) === JSON.stringify(S.STEP_TYPES)` and `d.step_read.properties.property.anyOf.length === 8` (becomes 9, with `anyOf[8]` the new pattern).
- **`selvedge/lib/plan-validate.mjs`** — keep: the closed problem list holding `'response_without_request',` gains `'response_without_action',`. The existing gate `if (isResponseRead(s.property) && !requested)` must count a preceding `wait_response` as a reply source. (The per-step origin check is not here: it lives in `plan-steps.mjs` `validateSteps`, see that entry.) Pinned by: `tests/test-request-step.sh` `PLAN_PROBLEMS lists response_without_request and prefix_mutation_refused`, and `tests/test-plan-validate.sh` `README lists every PLAN_PROBLEMS code (AC20)`. That second pin is why subtask 1 also adds the `response_without_action` bullet to README's lint-code list.
- **`selvedge/schemas/plan.schema.json`** and **`selvedge/schemas/verdict.schema.json`** — keep: both step-type enums `"enum": ["goto", "click", "fill", "select", "check", "press", "wait_for", "request", "read", "expect"]` equal `STEP_TYPES` (add `wait_response` in the same position as in `STEP_TYPES`). `plan.schema.json` gains `"step_wait_response": {` beside `"step_wait_for": {`, with a `oneOf` `$ref` in `STEP_TYPES` order. Pinned by: `tests/test-plan-validate.sh` `d.step.oneOf.map((r) => r.$ref), S.STEP_TYPES.map((t) => "#/$defs/step_" + t)` and `tests/test-verdict.sh` `step type / op / data_state enums equal`.
- **`selvedge/lib/runner/steps.mjs`** — keep: `export const RESPONSE_TEXT_CAP = 64 * 1024;` and `if (reply.truncated === true) return null;` apply to a caught response too. The throw `no request step has replied in this criterion` stays for a read with no reply source; a `wait_response` that caught nothing must yield a null read (AC8), never this throw (which would be BLOCKED `step_failed`). Reuse: `responseJsonValue` / `responseJsonEach` for the caught body. Fired by: `runStep` for goto/click/…/request.
- **`selvedge/lib/runner/execute.mjs`** — keep: `const state = { reply: null }; // the criterion's last request reply` (the caught response lands in `state.reply`), and `const action = ACTION_TYPES.includes(step.type);` (the stuck-screen logic must not count `wait_response` as an action). Reuse: the `page.on('request', (r) => pending.add(r));` event idiom. Mirror: arm the recorder right after `const tracker = trackRequests(page);`, before the step loop. Pinned by: `tests/test-run.sh` `the runner modules never import playwright by name` (extend its file list to `action-responses.mjs`).
- **`selvedge/lib/runner/evidence.mjs`** — mirror: the writer `if (step.type === 'request') line.request = requestRecord(step, status);` and the reader `export function evidenceLineProblem(line)`, with its closed key check `Object.keys(v).sort().join() === 'json_keys,method,status,url'` and optional list `optional: Object.freeze(['error', 'stable_wait', 'request'])`. A `wait_response` line gets its own closed record: `method`, `url` (the plan's pattern), `path`, `status`, `matched` and `body` (`json|not_json|empty|truncated`), or `status: null` with `matched: 0` when nothing matched. The read step's line is unchanged: no new key on it. Writer and reader change together. Keep: never a body, a header value or a query value in it.
- **`selvedge/lib/comment-render.mjs`** — keep: `if (type === 'goto' || type === 'request') {`. A `wait_response` shows its method and URL path only, never a query, and the cookie-read rule (no read value published for a plan that reads a cookie) extends to `response_set_cookie`.
- **`selvedge/lib/snapshot.mjs`** — keep: `replies.push({ step: i, method: steps[i].method` and `result.replies = replies.map(` (the `requests` list is redacted with `redactValues` the same way). The prefix refusal of `wait_response` comes from `PREFIX_STEP_TYPES` in `plan-steps.mjs` (subtask 1), and snapshot.mjs adds no check of its own.
- **`selvedge/agents/verifier.md`** — keep: within its frontmatter `token_budget` (prompt bytes / 4) and the `## Workflow` command order. Pinned by: `selvedge/tests/test-adapter.sh` (`its \`## Workflow\``, `within token_budget`). Raise `token_budget` only with a measured reason.
- **`selvedge/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json`, `selvedge/CHANGELOG.md`** — keep: the first `## <X.Y.Z> — <YYYY-MM-DD>` heading equals `plugin.json`'s `version`; the marketplace `selvedge` entry's description equals `plugin.json`'s, and its version matches. Pinned by: `selvedge/tests/check-release.sh` (`the FIRST such heading's version equals plugin.json's version`) and `selvedge/tests/test-adapter.sh`. The description is not changed by this release.
- **`selvedge/README.md`, `selvedge/eval/results.json`** — keep: the generated block between `<!-- selvedge-eval-results:begin (generated by node selvedge/eval/harness.mjs readme; do not edit) -->` and `<!-- selvedge-eval-results:end -->` and `results.json` itself are written only by `harness.mjs` (`run`, then `readme`), never by hand, and must pass `node selvedge/eval/harness.mjs check-readme`. Every PLAN_PROBLEMS code keeps a `- \`<code>\` — ` bullet in the plan-lint problems list. Pinned by: `selvedge/tests/test-eval-harness.sh` (`check-readme`) and `selvedge/tests/test-plan-validate.sh` (`README lists every PLAN_PROBLEMS code (AC20)`).
- **`selvedge/tests/test-plan-validate.sh`, `selvedge/tests/test-run.sh`, `selvedge/tests/test-snapshot.sh`** — reuse each suite's own helpers (`ok() { pass=$((pass + 1));`, `want_problem() {` in test-plan-validate.sh, `run() {` in test-run.sh), its temp-HOME set-up and the shared fixture app. Keep: a browser arm that cannot install Playwright SKIPs outside CI and FAILs under CI (test-run.sh's `playwright_install_failed` convention). Never add a new harness.
- **`selvedge/tests/fixtures/app-server.mjs`** — keep: the hit counter `/control/hits?path=<path>` and `if (url.pathname === '/api/login' && req.method === 'POST') {`. Reuse them for AC13 rather than adding a second counter.

## Closed enumerations touched

> Sibling grep at base `1166b0773a4db1bdb70d8281cdcdff6598f3be4b`: `grep -rnF "wait_for" selvedge/lib selvedge/schemas selvedge/prompts selvedge/README.md` → hits in plan-steps.mjs, plan-validate.mjs, auth-state.mjs, runner/steps.mjs, runner/execute.mjs, snapshot.mjs, plan.schema.json, verdict.schema.json, planner.md, README.md. `grep -rnF 'at_load_misused' --exclude=CHANGELOG.md selvedge` → plan-validate.mjs, README.md, tests/test-plan-validate.sh.

- **`wait_response`** (sibling: `wait_for`) — must be named in:
  - `selvedge/lib/plan-steps.mjs` — `export const STEP_TYPES = Object.freeze([` and the per-type field table — extend.
  - `selvedge/schemas/plan.schema.json` — `"enum": ["goto", "click", …]` + `"step_wait_for": {` sibling def + `oneOf` — extend.
  - `selvedge/schemas/verdict.schema.json` — step `type` enum — extend.
  - `selvedge/prompts/planner.md` — the `## Steps` list (`- \`wait_for\` — \`locator\`, \`state\``) — extend.
  - `selvedge/README.md` — the steps list (`- \`wait_for\` — \`locator\`, \`state\``) — extend.
  - `selvedge/lib/runner/steps.mjs` — `case 'wait_for':` in `runStep` — no change: `wait_response` is handled in `execute.mjs`, not by `runStep`.
  - `selvedge/lib/snapshot.mjs` — prefix step list in the usage text (`press, wait_for, request; at most 15`) — no change: a prefix refuses `wait_response`.
  - `selvedge/lib/auth-state.mjs`, `selvedge/lib/plan-validate.mjs` (absence checks) — no change: these are uses of `wait_for`, not lists of step types.
- **`response_without_action`** (sibling: `at_load_misused`) — must be named in:
  - `selvedge/lib/plan-validate.mjs` — the closed problem list (`'at_load_misused',`) — extend (subtask 1).
  - `selvedge/README.md` — the lint-code list (`- \`at_load_misused\` —`) — extend (subtask 1; pinned by test-plan-validate.sh AC20).
  - `selvedge/tests/test-plan-validate.sh` — new `want_problem` case — extend.
- **`wait_response` excluded from prefixes** (sibling: `read`/`expect` exclusions) — `selvedge/lib/plan-steps.mjs` `PREFIX_STEP_TYPES = Object.freeze(STEP_TYPES.filter(` — extend the filter (subtask 1); `selvedge/lib/snapshot.mjs` usage text (`press, wait_for, request; at most 15`) — no change, because the prefix list stays the same.
- **`wait_response` evidence record** (sibling: the `request` record) — must be named in:
  - `selvedge/lib/runner/evidence.mjs` — `optional: Object.freeze(['error', 'stable_wait', 'request'])` plus its per-key check map (`request: (v) => isPlainObject(v) && Object.keys(v).sort().join() === 'json_keys,method,status,url'`) plus `if ((line.type === 'request') !== ('request' in line))` — extend with the new key, its closed key set and the same type-pairing check.
  - `selvedge/README.md` — the evidence-line description (`a \`request\` step also carries \`request\` — \`{method, url, json_keys, status}\``) — extend.
- **`response_set_cookie:<name>`** (sibling: `cookie_attribute:`) — `plan-steps.mjs` read patterns, `plan.schema.json` `property` `anyOf` (appended as `anyOf[8]`), `tests/test-plan-validate.sh`'s schema-equality arm (`d.step_read.properties.property.anyOf.length === 8` → 9, plus an `anyOf[8].pattern === S.READ_RESPONSE_SET_COOKIE_PATTERN` check), the schema's `property` description, `planner.md`, `README.md` reads list — extend.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `selvedge/tests/test-plan-validate.sh` — `response_without_action` want_problem (AC11) | delete `add(id, 'response_without_action'` in `selvedge/lib/plan-validate.mjs` |
| `selvedge/tests/test-plan-validate.sh` — `wait_response` to an unlisted origin is `origin_not_allowed` (AC12) | remove `wait_response` from the type test in `validateSteps` that routes a step's `url` through the origin checks in `selvedge/lib/plan-steps.mjs` |
| `selvedge/tests/test-run.sh` — 401 PASS / 200 FAIL (AC1, AC2) | in `selvedge/lib/runner/execute.mjs`, delete the line that assigns the caught response to `state.reply` |
| `selvedge/tests/test-run.sh` — early response still caught (AC7) | move the recorder arming from before the step loop to the `wait_response` step itself in `selvedge/lib/runner/execute.mjs` |
| `selvedge/tests/test-run.sh` — no match ⇒ NOT_VERIFIABLE `no_value_read` (AC8) | make the no-match branch in `selvedge/lib/runner/execute.mjs` throw (step_failed) instead of leaving the reply empty |
| `selvedge/tests/test-run.sh` — cookie value never in evidence (AC4) | in `action-responses.mjs`, return the raw `Set-Cookie` header string instead of the flags summary |
| `selvedge/tests/test-run.sh` — first match + matched count (AC9) | pick the last matching response instead of the first in `selvedge/lib/runner/action-responses.mjs` |
| `selvedge/tests/test-run.sh` — hit count equal with and without the step (AC13) | add a `fetch` of the matched URL inside the `wait_response` handler |
| `selvedge/tests/test-plan-validate.sh` — prefix `wait_response` is `prefix_step_not_allowed` (AC13b) | drop the `wait_response` exclusion from the `PREFIX_STEP_TYPES` filter in `selvedge/lib/plan-steps.mjs` |
| `selvedge/tests/test-run.sh` — `response_json:/echo` read redacted in evidence and comment (AC3) | flip `const out = redactDeep(line, secrets);` → `const out = line;` in `selvedge/lib/runner/evidence.mjs` |
| `selvedge/tests/test-run.sh` — non-JSON body ⇒ `no_value_read` with `body: not_json` in the step record (AC10) | classify every caught body as `json` in `selvedge/lib/runner/action-responses.mjs` |
| `selvedge/tests/test-run.sh` — `response_header:set-cookie` on a caught reply reads no value (AC4) | keep `set-cookie` in the header map that `selvedge/lib/runner/action-responses.mjs` records |
| `selvedge/tests/test-run.sh` — the evidence reader refuses a `wait_response` record with an extra key | add a key to the `wait_response` closed key set in `selvedge/lib/runner/evidence.mjs` |
| `selvedge/tests/test-snapshot.sh` — `requests` list with no query values (AC5) | keep `url.search` in the path the request list records in `selvedge/lib/runner/action-responses.mjs` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Engine: `wait_response` step, `response_set_cookie` read, recorder, lint, evidence, comment | AC1–AC4, AC7–AC13, AC13b, AC14 (validate + run suites) | 12 modify, 1 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Snapshot `requests` list + planner prompt + verifier agent | AC5, AC6, AC14 (snapshot suite) | 4 modify, 0 create | `skills/unit-testing/SKILL.md` | BLOCKED (by #1) |
| 3 | README, release bump, tuning eval + evidence | AC14 (whole gate), AC15 | 5 modify, 1 create | `skills/quality-checklist/SKILL.md` | BLOCKED (by #2) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "selvedge/lib/runner/action-responses.mjs"}
  - {kind: "symbol", path: "selvedge/lib/plan-steps.mjs", name: "wait_response"}
  - {kind: "symbol", path: "selvedge/lib/plan-validate.mjs", name: "response_without_action"}
  - {kind: "symbol", path: "selvedge/schemas/plan.schema.json", name: "step_wait_response"}
  - {kind: "symbol", path: "selvedge/schemas/verdict.schema.json", name: "wait_response"}
  - {kind: "symbol", path: "selvedge/lib/plan-steps.mjs", name: "response_set_cookie"}
requires: []
lanes:
  - "selvedge/lib/plan-steps.mjs"
  - "selvedge/lib/plan-validate.mjs"
  - "selvedge/schemas/plan.schema.json"
  - "selvedge/schemas/verdict.schema.json"
  - "selvedge/lib/runner/action-responses.mjs"
  - "selvedge/lib/runner/steps.mjs"
  - "selvedge/lib/runner/execute.mjs"
  - "selvedge/lib/runner/evidence.mjs"
  - "selvedge/lib/comment-render.mjs"
  - "selvedge/tests/test-plan-validate.sh"
  - "selvedge/tests/test-run.sh"
  - "selvedge/tests/fixtures/app-server.mjs"
  - "selvedge/README.md"
external_requires:
  - "Playwright page `request`/`response` events and `Response.headerValues('set-cookie')` (resolved at run time; already a Selvedge runtime dependency)"

# Subtask 2
provides:
  - {kind: "symbol", path: "selvedge/lib/snapshot.mjs", name: "requests"}
  - {kind: "symbol", path: "selvedge/prompts/planner.md", name: "wait_response"}
  - {kind: "symbol", path: "selvedge/agents/verifier.md", name: "requests"}
requires:
  - {from: "1", kind: "file", path: "selvedge/lib/runner/action-responses.mjs"}
  - {from: "1", kind: "symbol", path: "selvedge/lib/plan-steps.mjs", name: "wait_response"}
lanes:
  - "selvedge/lib/snapshot.mjs"
  - "selvedge/tests/test-snapshot.sh"
  - "selvedge/prompts/planner.md"
  - "selvedge/agents/verifier.md"
external_requires: []

# Subtask 3
provides:
  - {kind: "symbol", path: "selvedge/README.md", name: "wait_response"}
  - {kind: "symbol", path: "selvedge/CHANGELOG.md", name: "wait_response"}
  - {kind: "file", path: "selvedge/docs/evidence/action-caused-response-read.md"}
requires:
  - {from: "2", kind: "symbol", path: "selvedge/prompts/planner.md", name: "wait_response"}
  - {from: "1", kind: "symbol", path: "selvedge/lib/plan-validate.mjs", name: "response_without_action"}
lanes:
  - "selvedge/README.md"
  - "selvedge/CHANGELOG.md"
  - "selvedge/.claude-plugin/plugin.json"
  - ".claude-plugin/marketplace.json"
  - "selvedge/eval/results.json"
  - "selvedge/docs/evidence/action-caused-response-read.md"
external_requires:
  - "the eval tuning targets and planner access that `node selvedge/eval/harness.mjs run --set tuning` brings up (network + model tokens)"
```

Release rule for subtask 3: Selvedge releases on its own (CLAUDE.md §"Plugin Layout"). Bump `selvedge/.claude-plugin/plugin.json`, the `selvedge` entry's `version` in `.claude-plugin/marketplace.json` and a new top `## <X.Y.Z> — <date>` heading in `selvedge/CHANGELOG.md` together, to the next minor after the live `plugin.json` version at the time of the bump (never a hard-coded number). Never write a `changelog.d/` fragment. Run the tuning eval on the bumped engine so the report's `selvedge_version` is the new one.

## Context Pack

### Pack 1
- check: bash selvedge/tests/test-plan-validate.sh && bash selvedge/tests/test-run.sh && bash selvedge/tests/test-request-step.sh && bash selvedge/tests/test-verdict.sh
- selvedge/lib/plan-steps.mjs:14-110 — STEP_TYPES, the per-type fields, isActionStep, READ_PROPERTIES and read patterns
- selvedge/lib/plan-validate.mjs:150-200 — the response_without_request and at_load_misused rules
- selvedge/lib/runner/execute.mjs:76-82 — trackRequests: the page event idiom the recorder copies
- selvedge/lib/runner/execute.mjs:186-285 — the step loop: where the recorder is armed and the `wait_response` branch goes
- selvedge/lib/runner/steps.mjs:312-351 — readValue: response reads off state.reply
- selvedge/lib/runner/evidence.mjs:120-175 — evidenceLineProblem's closed record checks
- selvedge/lib/runner/evidence.mjs:240-275 — requestRecord and stepLine (the writer)
- selvedge/tests/fixtures/app-server.mjs:245-300 — the hit counter and the /api/login route

### Pack 2
- check: bash selvedge/tests/test-snapshot.sh
- selvedge/lib/snapshot.mjs:425-495 — the prefix loop, replies and their redaction
- selvedge/prompts/planner.md:104-200 — the steps list and the request-step section the new section sits beside
- selvedge/agents/verifier.md:51-60 — the snapshot call the verifier makes

### Pack 3
- check: bash selvedge/tests/run.sh
- selvedge/CHANGELOG.md:1-40 — the release heading format and the current top entry
- selvedge/README.md:540-640 — the steps, reads and lint-code lists
- selvedge/eval/README.md:1-60 — how to run the tuning set and the harness reason tokens

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2 ──→ Subtask 3
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | none (2 imports 1's module) | YES (requires) |
| Subtask 2 | Subtask 3 | none (3 documents 1 and 2) | YES (requires) |
| Subtask 1 | Subtask 3 | `selvedge/README.md` (1 adds one lint-code bullet; 3 writes the rest) | YES (ordered 1 → 2 → 3 through requires: legal sequential sharing) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after 1)
- **Batch 3:** Subtask 3 (after 2)
- **Recommended workers:** 1
- **Estimated batches:** 3

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md` |
| 3 | `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the requirement's premise is stale. The `request` step (0.11.0) already answers most status/cookie criteria, and the 0.12.1 held-out gate is met. | MEDIUM | Owner decision 2026-12-09: build it, reuse the `response_*` reads and the evidence and redaction rules, and restate Validation 2 (AC15) so it cannot pass vacuously on false-PASS. The non-goal "no API step" is now historical; this change adds no request sending (AC13). The second non-goal ("no headers other than Set-Cookie flags, no whole bodies") is also superseded by the same decision. `response_text` and `response_header` apply to a caught reply under the existing 64 KiB cap and redaction, and a caught reply's headers never hold `set-cookie`, `cookie` or `authorization` (AC4). |
| AC15 rests on a model-driven tuning run: planner variance could push `side_effect_not_observable` to 2/72, or leave no criterion planned with `wait_response`, with no engine defect. | MEDIUM | Run once and report it as measured. When the condition misses, the evidence file names the criteria and their planner notes, and it carries no `Verdict: PASS` line, so the item parks for the owner. Never re-run the eval until it passes. |
| The owner's 2026-12-09 LP-CLARIFY decision (Validation 2 restated; non-goals 1–2 superseded) is recorded only in this brief, while the requirement says `Owner decisions: none recorded`. | LOW | Subtask 3's CHANGELOG entry names the decision, and the wave coordinator should add it to the requirement's `## Owner decisions`. |
| Feasibility (Phase 2.5): the scope is past one worker's context bound. | MEDIUM | 3 sequential subtasks with `requires` edges; no file is shared between subtasks. |
| Feasibility (Phase 2.5): AC15's tuning run needs live targets and about 4.5M planner tokens, and can fail on environment. | HIGH | Run it once, on the bumped engine. On `browser_unavailable` / `target_unavailable`, commit the harness's error line in the evidence file with no `Verdict: PASS` line, so the validation gate parks the item. Never hand-edit `results.json`. |
| Feasibility (Phase 2.5): paths outside the requirement's Touches (`verdict.schema.json`, `action-responses.mjs`, the evidence file). | MEDIUM | Recorded in `## Scope widening` as `pending-coordinator`, for the wave coordinator's re-gate. |
| A JSON field or a `Set-Cookie` could hold a secret. | MEDIUM | Read one named pointer only, through the existing redaction. `response_set_cookie` never carries the value (AC4 greps every output). Evidence carries no body, header value or query value. |
| `wait_response` widens what a PR author's page can influence. | MEDIUM | It must follow an action (AC11), its origin must be in `origins` (AC12), and it sends nothing (AC13). Requests still pass both guard layers; the recorder only observes. |
| A response that completes before the step starts is missed (a race). | MEDIUM | The recorder is armed before the step loop and tags requests by the action index (AC7, with its pin mutation). |
| Sibling lane (`selvedge-read-only-mode-and-ready-check`) also bumps Selvedge's release files and README. | MEDIUM | Bump from the live `plugin.json` version at bump time; on a conflict after a sibling merges, re-fold onto the next minor rather than resolve by hand. |
| `test-snapshot.sh` (499) and `snapshot.mjs` (529) sit at the Module layout threshold. | LOW | Logic lives in `action-responses.mjs`; snapshot.mjs only wires it, and the test appends are justified in the File Impact Map. |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 3
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-09-selvedge-action-caused-response-read.md
```

## Outcome
- **Status:** completed
- **Completed:** 2026-12-09T11:30:21Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1135
- **Branch:** feature/selvedge-action-caused-response-read
- **Files changed:** 21
- **Heal loop ran:** true
- **Heal decision:** PASS
- **Heal iterations:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** unknown (no_driver_handover)
- **Summary:** Resumed at FINALIZE point 5 (children now settled), committed the three sequential subtasks (wait_response step, response_set_cookie read, action-response recorder, snapshot requests list, planner/verifier guidance, selvedge 0.13.0), opened PR #1135. Phase 4.5 fixed two reproduced HIGH findings (path-form redaction leak in encodedForms; wait() falling back to a later match at the timeout) and passed on round 3 with required CI green; 5 LOW findings dismissed below the MEDIUM fix floor.

## Not verified
- **AC15 tuning report (selvedge/eval/results.json)** — eval ran once and stopped target_unavailable (psql not on PATH) after 11 variant targets, before scoring; no report, Validation 2 NOT met, item parks for owner (subtask 3)
- **README/CHANGELOG rendering on GitHub** — not checked (subtask 3)
- **Live planner run following the new planner.md guidance (AC15)** — depends on the tuning eval (subtask 2)
- **README snapshot section lists only replies** — subtask 3 lane (subtask 2)
- **wait_response guard-refusal branches** — no fixture/test (subtask 1)
- **action-responses.mjs requests() list** — subtask 2 consumer (subtask 1)
- **run.mjs pre-launch host_not_allowed for a wait_response url** — outside the lane; lint covers it (subtask 1)
