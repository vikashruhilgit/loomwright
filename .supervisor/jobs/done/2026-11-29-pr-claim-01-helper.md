# Supervisor Job: PR claim 01 — `pr-claim.sh` helper (CLAIM.md v1 take / renew / release / assert, plus the `release --parked` handover)

## Environment
- **Project:** ~/orca/workspaces/ai-agent-manager/tope
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: vikashruhilgit/orca-claim-automate
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 2 (source requirement is a gitignored `.supervisor/` file synced via the metadata branch, so its provenance is not in git history; 18 other worktrees exist, none orphaned by this run)
- **Source requirement:** .supervisor/requirements/orca-claim/2026-11-28-065541-pr-claim-01-helper.md
- **Base commit:** f20475ad4945c6b08b875cbe2986d09091409807

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash + `gh` + `jq`, the same stack as every `loomwright/scripts/*.sh`; `node` is used only to run an external, already-compiled `claim-step.js` and is runtime-optional |
| 2 | Dependency Availability | GO | No new dependency is added to this repo. The Orca CLI and the loomwright-orca checkout are runtime-optional and detected at run time; without them the park falls back to release plus label |
| 3 | Architecture Fit | GO | A standalone helper in `loomwright/scripts/` with a co-located `test-*.sh` (auto-globbed by `run-self-tests.sh`), fail-SAFE on release paths and fail-CLOSED on in-scope read/write failure, matching CLAUDE.md's bimodal failure philosophy |
| 4 | Scope vs Supervisor Capability | CAUTION | About 27 acceptance criteria; the helper plus its stubbed test will exceed 800 changed lines, so the brief splits for `context-bound` into two sequential subtasks that share files |
| 5 | Hard Blockers | CAUTION | Validation 2 (live round trip) needs a throwaway PR in `vikashruhilgit/studio-sandbox` (exists, public) and a throwaway Orca bot; creating the bot may need the owner. Two needed files are outside the item's Touches (see Risk Assessment) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add one deterministic claim helper, `loomwright/scripts/pr-claim.sh`, that implements loomwright-orca CLAIM.md v1 exactly (take / renew / renew-if-due / release / assert / holder / session-check) and the HANDOFF.md §5 park (`release --parked`: hand the claim to `pr-merge` via the reference `claim-step.js`, add `loomwright:parked`, send the v1 handoff with `orca orchestration send`), with a stub-driven test suite.

**Problem Statement:**
A repo owner running both Orca bots and Loomwright on `vikashruhilgit` repos needs every Loomwright surface to take, renew and release the PR claim the same way, so the Orca bots read Loomwright's markers as valid and the merge bot can be woken on a park.
Currently, Loomwright takes no claim at all, so the `claim-guard` hook can refuse a drain's push mid-round and the `pr-merge` bot has no signal for PRs Loomwright's gate parked (Orca's `github.labeled` trigger ignores labels the owner's own account adds).
Success looks like `bash loomwright/scripts/test-pr-claim.sh` passing every stubbed leg below, and a recorded live round trip in `docs/evidence/pr-claim-live.md`. Wiring the helper into drains and `/automate` is items 02 and 03, not this one.

## Design decisions
- decision: where the claim helper lives (T2 — a new script)
  chosen: a new standalone `loomwright/scripts/pr-claim.sh` with subcommands, named in the item's Touches
  rejected: a new subcommand module under `loomwright/scripts/automate-helpers.d/` — blast radius `no`: `automate-helpers.sh` is the sole `gh pr merge --squash` executor's home and items 02 (review-pr drains) must call the helper without loading the automate engine
  rejected: a TypeScript port beside loomwright-orca's `src/claim.ts` — fits-stack `no` (the plugin's runtime scripts are Bash) and lockfile `no` (no TS toolchain in `loomwright/scripts`)
  evidence: `ls loomwright/scripts | grep -iE '^(gh|pr)'` shows no claim helper; every hook/drain caller in `loomwright/scripts` is Bash; Touches names `loomwright/scripts/pr-claim.sh`
  revisit when: a second runtime (the SDK runner) needs the claim, at which point a shared library beside `src/claim.ts` may be cheaper
  status: confirmed
- decision: how the park hands the claim to `pr-merge` and wakes it (T3 — new external integration with the Orca CLI and loomwright-orca's `claim-step.js`)
  chosen: shell out to the committed, compiled `<checkout>/cli/lib/cli/src/claim-step.js handover` (loomwright-orca PR #7 `a1de67b`) under a 20 s watchdog, then `"${ORCA_CLI_COMMAND:-orca}" orchestration send … --body-file -`, both detected at run time with release-plus-label as the fallback
  rejected: reimplementing `handover` in Bash — reversibility `no` (two implementations of the no-gap swap would drift; the requirement makes `claim-step.js` the one implementation)
  rejected: label-only wake-up — blast radius `yes` but it does not work: Orca's `github.labeled` trigger ignores labels added by the owner's account (loomwright-orca `docs/bots/pr-merge.md` §"Wake-ups")
  evidence: requirement Part B and Owner decisions 2026-11-28 (final answer); `command -v orca node` resolves on this Mac; `~/Documents/work/personal/loomwright-orca` holds `src/claim.ts` with `HOLDER_RE` and `MARKER_RE`
  revisit when: Orca's `github.labeled` fires for owner-added labels, or CLAIM.md / HANDOFF.md move past v1
  status: confirmed

## Acceptance Criteria

All criteria are carried forward verbatim in substance from the source requirement; "AC A<n>" / "AC B<n>" number them for the subtask table.

**Part A — one claim helper (`loomwright/scripts/pr-claim.sh`)**

- [ ] **A1** Given a PR on a repo whose owner is in `LOOMWRIGHT_CLAIM_OWNERS` (default `vikashruhilgit`), when `pr-claim.sh take <pr_url>` runs and no counting live marker exists, then it posts exactly one comment whose first line is `<!-- loomwright-claim v1 holder=<id> kind=loomwright lease_until=<now+lease, ISO second precision, Z> -->`, re-reads the comments, and only once that re-read shows our marker as the holder adds the `loomwright:claimed` label and removes `loomwright:parked` if present (a lost race leaves both labels untouched), prints `taken holder=<id> lease_until=<ts> comment=<id>` and exits 0.
- [ ] **A2** Given a counting live marker from another holder, when `take` runs, then it writes nothing and prints `held holder=<their id> kind=<their kind> lease_until=<ts>` with exit 10.
- [ ] **A3** Given a live marker of this holder, when `take` runs, then it edits that comment in place (a renew), deletes any duplicate markers of this holder, removes `loomwright:parked` if present, prints `renewed …` and exits 0. It never posts a second marker.
- [ ] **A4** Given a rival marker created before ours appears between our create and our re-read, when `take` runs, then it deletes its own comment and prints `held holder=<winner> … reason=lost-race` with exit 10.
- [ ] **A5** Given markers whose author's `author_association` is not `OWNER`, `MEMBER` or `COLLABORATOR`, a version other than `v1`, a kind other than `orca-bot|loomwright`, an invalid holder or an unparseable `lease_until`, then those markers never count (each case a test fixture). Lease parsing follows CLAIM.md's `lease_until` row (`ISO-8601 UTC, second precision, \`Z\` suffix … Unparseable: ignored.`): the second-precision `Z` form parses; because the reference reader (`src/claim.ts`, `Date.parse`) also accepts fractional seconds before `Z`, the helper truncates a `.<digits>Z` fraction before parsing so a marker Orca counts as live is never missed (avoiding two holders), and any other form (offsets, no `Z`) is unparseable. A reader-side parity fixture leg pins both (`…T12:30:00.123Z` counts; `…T12:30:00+00:00` does not).
- [ ] **A6** Given two counting live markers, then the holder is the one with the earlier `created_at`, ties broken by the lower comment id; an expired marker (`now >= lease_until`) never counts.
- [ ] **A7** Given an expired marker of this holder and no live one, when `renew` runs, then it refuses with `expired` (exit 11) and writes nothing; the caller must `take` again.
- [ ] **A8** When `release <pr_url>` runs, then it deletes every marker comment of this holder, removes `loomwright:claimed` only when no other counting live marker remains (404 = already gone), and exits 0 on every path (fail-safe).
- [ ] **A9** `release <pr_url> --parked` is the park path specified in Part B; it never leaves two holders and never leaves a gap while the handover succeeds.
- [ ] **A10** Given a repo whose owner is not in scope, or no `gh` binary on PATH, when any subcommand runs, then it makes no GitHub call (asserted by an empty stub-gh call log), prints `skipped reason=out_of_scope|gh_unavailable` and exits 0.
- [ ] **A11** Given an in-scope repo and a failing comment read or write (non-zero `gh`, unparseable JSON, a comment that does not read back as a counting marker), when `take`, `renew` or `assert` runs, then it prints `unreadable reason=<first error line>` and exits 12 (fail CLOSED); `release` stays exit 0.
- [ ] **A12** `pr-claim.sh assert <pr_url>` exits 0 only when this holder holds a live claim with at least 5 minutes left (or the scope check printed `skipped`), else 10/11/12 as above. It writes nothing.
- [ ] **A13** Given any successful `take` (taken or renewed) on a PR carrying `loomwright:parked`, then the label is gone afterwards. A failed removal is reported (`parked_label=remove_failed`) and does not undo the take. Test legs: fresh take, take-as-renew, lost race (label kept).
- [ ] **A14** `pr-claim.sh holder [--run-id <id>]` prints the holder id, resolved in this order: `--holder <id>` flag, then `$LOOMWRIGHT_CLAIM_HOLDER`, then a generated `loomwright@<host>/<run-id>`. A flag or env value that does not start with `loomwright@` exits 2. `<host>` is `hostname -s` with a trailing `.local` stripped, every character outside `A-Z a-z 0-9 . _ : @ / + -` replaced by `-`, cut to 40 chars; `<run-id>` gets the same character rule. The whole id is cut to 100 chars. A result that is empty or still fails `^[A-Za-z0-9._:@/+-]{1,100}$` exits 2, and so does an explicit flag or env value that fails it (refused, never silently rewritten). Test legs: host `My Mac.local` ⇒ `loomwright@My-Mac/<id>`; a 150-char run id ⇒ a 100-char holder; a space in the env value ⇒ exit 2; env `pr-merge` ⇒ exit 2.
- [ ] **A15** The holder lives in the session env, never in a command prefix: there is no `write-prefix` subcommand, and no model-facing instruction carries a `LOOMWRIGHT_CLAIM_HOLDER=` prefix — a prompt-lint leg in `test-pr-claim.sh` greps `loomwright/agents`, `loomwright/skills`, `loomwright/commands` and the instruction text the scripts print, and fails on one (a script setting the variable in its own child's env is allowed). `pr-claim.sh session-check <holder>` exits 0 when `$LOOMWRIGHT_CLAIM_HOLDER` is exactly `<holder>`, otherwise prints `session_mismatch session=<value|unset> holder=<holder>` and exits 13; it writes nothing and makes no GitHub call. Test legs: equal ⇒ 0; unset ⇒ 13 `session=unset`; different ⇒ 13.
- [ ] **A16** Lease defaults to 60 minutes (`LOOMWRIGHT_CLAIM_LEASE_MIN`, 10–120 accepted, else exit 2); no marker is ever written with `lease_until` past now+120 min. `renew-if-due` renews only when under half the lease remains.
- [ ] **A17** Parity: `loomwright/scripts/fixtures/pr-claim-contract-v1.json` carries `src/claim.ts`'s marker strings and its `HOLDER_RE` / `MARKER_RE` (`/^[A-Za-z0-9._:@/+-]{1,100}$/`, `/<!-- loomwright-claim v1 holder=(\S+) kind=(\S+) lease_until=(\S+) -->/`), and a test leg checks the helper's written marker and holder rule against it.

**Part B — the park (`release --parked`)**

- [ ] **B1** `pr-claim.sh release <pr_url> --parked [--reason <text>] [--holder <id>]` runs in order: (1) pre-checks before any write (out of scope, no `gh`, `LOOMWRIGHT_ORCA_PARK_HANDOFF=0`, no Orca CLI, no `claim-step.js`, unreadable head) — any of them goes to the fallback with no handover; (2) hand over: `LOOMWRIGHT_CLAIM_HOLDER=<holder> node <checkout>/cli/lib/cli/src/claim-step.js handover --repo <owner/repo> --pr <n> --to ${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} --lease-minutes 60` (holder in the child's env), success only on top-level `"ok": true`; (3) add `loomwright:parked`; (4) send the handoff; output `released parked=added|failed handover=done handoff=sent`, exit 0; (5) fallback on a refused handover or any pre-check: plain `release` first, THEN add `loomwright:parked`, no handoff; output `released parked=added|failed handover=refused|skipped handoff=skipped reason=<why>`, exit 0; (6) send fails after a successful handover: hand back with `claim-step.js handover --holder ${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} --to <holder>`, then the step 5 fallback; output `released parked=added|failed handover=done handoff=failed reason=<why> restored=true|false`, exit 0, with a stderr line when `restored=false`. A plain `release` never hands over, labels or sends.
- [ ] **B2** The send is exactly `"${ORCA_CLI_COMMAND:-orca}" orchestration send --to bot:${LOOMWRIGHT_ORCA_MERGE_BOT:-pr-merge} --type handoff --subject "handoff <owner/repo>#<n>" --body-file -` with the body on stdin, and the body is the HANDOFF.md v1 form: `loomwright-handoff v1` header first, then each once: `repo:`, `pr:`, `project:` (repo name), `dev-bot:`, `head:` (40-char lower-case live SHA), `round: 1`, `reason:` (whitespace runs collapsed to one space, trimmed, cut to 200 chars, `unspecified` when empty), `holder:`.
- [ ] **B3** `dev-bot` comes from `$LOOMWRIGHT_ORCA_DEV_BOT`; unset or empty ⇒ `dev-bot: none`; a value that is `none`, fails `HOLDER_RE`, or starts with `loomwright@` ⇒ `dev-bot: none` plus one `pr-claim: dev_bot_invalid value=<v>` stderr line. The run's holder goes on the `holder:` line only.
- [ ] **B4** The head comes from one live read, `gh pr view <n> -R <owner/repo> --json headRefOid`; a failed read or a non-40-hex value ⇒ fallback with `handover=skipped handoff=skipped reason=head_unreadable`.
- [ ] **B5** Fail-SAFE runtime detection: every path exits 0; out of scope / no `gh` ⇒ `skipped reason=out_of_scope|gh_unavailable` with no GitHub, `node` or orca call; `LOOMWRIGHT_ORCA_PARK_HANDOFF=0` ⇒ `reason=disabled`; `${ORCA_CLI_COMMAND:-orca}` not resolving with `command -v` to an executable ⇒ `reason=orca_unavailable`; no checkout, no regular-file `claim-step.js` or no `node` ⇒ `reason=claim_step_unavailable`. The send and each `claim-step.js` call run under a 20 s watchdog (background child + kill; no `timeout(1)`) that leaves no child behind. Every `failed`, `refused` and `skipped` (except `out_of_scope`) writes one `pr-claim: park handover=<status> handoff=<status> reason=<why> pr=<owner/repo>#<n>` stderr line.
- [ ] **B6** Checkout resolution, read-only: (1) `$LOOMWRIGHT_ORCA_CHECKOUT` when set and non-empty, used as given; (2) else the path before `/hooks/claim-guard/` in the one `PreToolUse` hook `command` ending in `# loomwright-claim-guard` in the user settings file (read with `jq`; quotes stripped; the file is `$LOOMWRIGHT_CLAUDE_SETTINGS` in tests, the real user settings path by default); no entry, two entries naming different checkouts, unreadable/malformed file or no `jq` ⇒ nothing resolved; (3) nothing ⇒ fallback with `reason=claim_step_unavailable`. Output names `checkout=env|claim_guard|none`. Test legs: env wins over a fixture naming another checkout; env unset + fixture with the guard entry ⇒ that checkout; no entry / malformed / two different entries ⇒ `checkout=none`, release then label, no `node` call.
- [ ] **B7** Existence check before the call: `[ -f <checkout>/cli/lib/cli/src/claim-step.js ]` before `node` runs; otherwise no `node` call. Test leg: resolved checkout without `claim-step.js` ⇒ empty stub-`node` log, log shows release then label.
- [ ] **B8** Anything but `ok: true` falls back. Test legs, each ending in release then label and no orca send: `{"ok":false,"reason":"held"}` exit 1; `{"ok":false,"error":"…"}` exit 2; `{"ok":"true"}`; `{}`; non-JSON text with exit 0; no output. Only `{"ok":true,…}` exit 0 proceeds.
- [ ] **B9** Never writes to the checkout: no write, build, `git` or `npm` inside it. Test: the checkout fixture's file listing and mtimes are identical before and after every leg.
- [ ] **B10** One place: `release --parked` in `pr-claim.sh` is the only code in `loomwright/` that runs `orchestration send` or `claim-step.js`, reads `ORCA_CLI_COMMAND`, `LOOMWRIGHT_ORCA_CHECKOUT` or `LOOMWRIGHT_ORCA_DEV_BOT`, or reads the `# loomwright-claim-guard` entry. A test leg greps `loomwright/scripts`, `loomwright/agents`, `loomwright/skills` and `loomwright/commands` (tests and docs excluded) and fails on any other hit.
- [ ] **B11** **Tests** (`test-pr-claim.sh`; a stub orca named by `ORCA_CLI_COMMAND` and a stub `claim-step.js` under a temp `LOOMWRIGHT_ORCA_CHECKOUT` each write their argv, one per line, their stdin and their `LOOMWRIGHT_CLAIM_HOLDER` to one shared log; exit code, stdout and stderr are set per leg):
  - (a) main path, `--reason "gate: required check ci failed (ubuntu)"`, `LOOMWRIGHT_ORCA_DEV_BOT=lw-dev`: the shared log shows, in order, the `handover … --to pr-merge` call (child env holder = the run's holder), the label add, the orca send; the send argv equals the line above exactly; no marker delete by Loomwright (the handover deleted it). The body has the header first and each field once, `dev-bot: lw-dev`, `holder:` the run's holder, `head` the stub-gh SHA, `round: 1`. A test-local copy of `parseHandoff`'s rules (header line, required fields, 40-hex head, `HOLDER_RE`, `none` allowed) accepts it. A reason with a newline and tab reads back collapsed to one line;
  - (b) `LOOMWRIGHT_ORCA_DEV_BOT` unset ⇒ `dev-bot: none`; set to `loomwright@x/y` ⇒ `dev-bot: none` plus the `dev_bot_invalid` stderr line;
  - (c) handover refused (stub `claim-step.js` prints `{"ok":false,"reason":"lost-race"}`, exit 1): the log shows the handover attempt, then the marker deletes, then the label add, and no orca call; output `handover=refused handoff=skipped reason=lost-race`;
  - (d) orca absent, no checkout resolved (env unset and a settings fixture with no guard entry), `LOOMWRIGHT_ORCA_PARK_HANDOFF=0`, a head read failure: each makes no `claim-step.js` and no orca call, and the log shows release then label;
  - (e) send exits 1 with stderr `There is no bot named pr-merge on this computer`: the log shows handover, label, send, the hand-back `handover --holder pr-merge --to <holder>`, then the release; output `handoff=failed reason=There is no bot named pr-merge on this computer restored=true`, exit 0. The same with the hand-back stub failing: `restored=false`;
  - (f) a send stub that sleeps past the watchdog: `handoff=failed reason=timeout`, then the hand-back, exit 0, and no child still running (found by a marker file the stub writes, not by a `pgrep -f` on the test's own command text);
  - (g) out of scope and a plain `release`: an empty `claim-step.js` and orca log; out of scope also an empty gh log.
  - (f) note: the 20 s watchdog deadline is overridable for tests only by `LOOMWRIGHT_CLAIM_WATCHDOG_S` (default 20); leg (f) sets a short value so the suite does not spend 20 s per hanging stub.
- [ ] **B12** Given the live round trip below (copied verbatim from the source requirement's Validation 2), when it is run, then a committed evidence file `docs/evidence/pr-claim-live.md` contains each step's command and fenced output and the line `Verdict: PASS for Validation 2` at column 0, and the PR body links to it. If the throwaway Orca bot cannot be created without the owner, the file records the steps that ran, names the missing precondition, and carries no PASS verdict line.
  > **Running system — live claim round trip:** against a throwaway PR in `vikashruhilgit/studio-sandbox`: take on a PR carrying a stale `loomwright:parked` (removed) → a second holder's take is refused → renew → `release --parked` shows the marker gone, `loomwright:claimed` removed and `loomwright:parked` present; the Orca panel shows the claim while held. On a second take, `release --parked` with `LOOMWRIGHT_ORCA_MERGE_BOT` pointed at a throwaway bot (the shared `pr-merge` bot may not exist yet) and `LOOMWRIGHT_ORCA_CHECKOUT` unset (so the checkout comes from the installed claim guard, `checkout=claim_guard`, at `a1de67b` or later) prints `handover=done handoff=sent`: the PR's one marker is the throwaway bot's, `loomwright:parked` is on, and the message shows in that bot's Home Chat with the v1 body (`dev-bot: none` with the env unset). With `ORCA_CLI_COMMAND` pointed at a missing path, the same call prints `handover=skipped handoff=skipped reason=orca_unavailable`, leaves no marker and the label on, and exits 0. With the bot name pointed at a bot that does not exist, it prints `handoff=failed … restored=true` and leaves no marker. Evidence: `docs/evidence/pr-claim-live.md`.

## Scope widening
- docs/evidence/pr-claim-live.md
- loomwright/docs/vendor-coupling-manifest.json
- loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md — owner note: lands with this PR as the 5 existing commits `5e1e802..731e7b1` from local branch `vikashruhilgit/loomwright-orca-pr-claim`, cherry-picked onto the feature branch by the coordinator; no worker authors or edits it (it is in no subtask's `lanes:`)
- accepted: LP-SCOPE 2026-11-29

## Executable Acceptance
- corpus-task: doc-currency-green
- corpus-task: version-consistent

## Touched-file invariants

> Grounded at base `f20475ad4945c6b08b875cbe2986d09091409807`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/docs/vendor-coupling-manifest.json`** (795 lines; read by the CI gate `scripts/check-vendor-coupling.sh`) — keep: an allowance value is the count the gate itself measured, never hand-typed (`A value is the count the gate itself measured on the commit that introduced or last raised it`); every new or raised allowance carries a new one-line reason (`One-line reason per path, REQUIRED for every allowance that is new or higher than the base manifest's`); an allowance for a path that does not exist is an error, so add it in the same commit as the file. reuse: the existing per-path `"allowances"` and `"allowance_reasons"` maps — add `loomwright/scripts/pr-claim.sh` to both (core class, default 0, `"core":` globs `loomwright/scripts/*`); never reclassify the script as `adapter`. mirror: the token is the literal `.claude/` in the `install_root` class (the `".claude/"` token under `install_root`); the test must reach the settings file through `LOOMWRIGHT_CLAUDE_SETTINGS` so `test-pr-claim.sh` needs no allowance (if it does, measure and add it the same way). pinned by: `scripts/test-check-vendor-coupling.sh`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-pr-claim.sh` — A5 `author_association` fixture legs | remove `COLLABORATOR` (or the whole association filter) from the counting-marker predicate in `loomwright/scripts/pr-claim.sh` ⇒ the NONE/CONTRIBUTOR fixture marker counts and the leg goes red |
| `loomwright/scripts/test-pr-claim.sh` — A6 ordering leg | flip the `created_at` comparison to latest-wins in `loomwright/scripts/pr-claim.sh` ⇒ the wrong holder is reported |
| `loomwright/scripts/test-pr-claim.sh` — A4 lost-race leg | delete the post-create re-read in `loomwright/scripts/pr-claim.sh` ⇒ `taken` is printed and the label is added |
| `loomwright/scripts/test-pr-claim.sh` — A10 scope legs | delete the out-of-scope early return in `loomwright/scripts/pr-claim.sh` ⇒ the stub-gh log is non-empty |
| `loomwright/scripts/test-pr-claim.sh` — A14 holder legs | delete the `loomwright@` prefix check in `loomwright/scripts/pr-claim.sh` ⇒ env `pr-merge` exits 0 |
| `loomwright/scripts/test-pr-claim.sh` — B1/B11(a) order leg | swap the label add and the send in `loomwright/scripts/pr-claim.sh` ⇒ the shared-log order check goes red |
| `loomwright/scripts/test-pr-claim.sh` — B8 `{"ok":"true"}` leg | loosen the `ok` test to truthiness (`.ok` instead of `.ok == true`) in `loomwright/scripts/pr-claim.sh` ⇒ the string-`"true"` leg proceeds to the send |
| `loomwright/scripts/test-pr-claim.sh` — B7 existence leg | delete the `[ -f …claim-step.js ]` check in `loomwright/scripts/pr-claim.sh` ⇒ the stub-`node` log is non-empty |
| `loomwright/scripts/test-pr-claim.sh` — B11(f) watchdog leg | delete the watchdog kill in `loomwright/scripts/pr-claim.sh` ⇒ the stub's marker file shows a surviving child / the leg exceeds its deadline |
| `loomwright/scripts/test-pr-claim.sh` — B10 one-place leg | add a stray `orchestration send` line to any other `loomwright/scripts/*.sh` in a scratch copy ⇒ the grep leg goes red |

These rows name code the subtasks write, so their literals are fixed at implementation; the worker records each mutation's exact literal in its result and the Phase 4.5 reviewer applies them (none is machine-applicable at brief time).

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Claim core: `holder`, `session-check`, `take`, `renew`, `renew-if-due`, plain `release`, `assert`, scope/gh gating, parity fixture, Part A tests and the prompt-lint leg | A1–A8, A10–A17 | 0 modify, 3 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | LAUNCHABLE |
| 2 | Park: `release --parked` (pre-checks, checkout resolution, watchdog, handover, label, send, hand-back), Part B tests, vendor-coupling allowance, changelog fragment, live evidence | A9, B1–B12 | 3 modify (2 from #1 + manifest), 2 create | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` | BLOCKED (by #1) |

### File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| claim helper | — | `loomwright/scripts/pr-claim.sh` (#1 creates, #2 extends) | HIGH |
| tests | — | `loomwright/scripts/test-pr-claim.sh` (#1 creates, #2 extends); `loomwright/scripts/fixtures/pr-claim-contract-v1.json` | HIGH |
| CI gate data | `loomwright/docs/vendor-coupling-manifest.json` (795 — the single authority for vendor allowances; append one allowance + one reason) | — | HIGH |
| release | — | `changelog.d/pr-claim-helper.md` | HIGH |
| evidence | — | `docs/evidence/pr-claim-live.md` | MEDIUM (depends on the throwaway bot) |

Not touched although listed in Touches: `loomwright/docs/prompt-token-budgets.json` — it budgets only agents, commands and skills (`jq keys` = `agents, commands, skills, …`); a script needs no entry.

**Module layout:** every responsibility is new and lands in a CREATE file. `pr-claim.sh` is the single home for both parts because AC B10 requires `release --parked` to be the only code in `loomwright/` that runs the Orca send and `claim-step.js` — a sourced part file would be a second place. The 20 s watchdog needs a child-tree kill; `kill_tree()` is already copied privately in `loomwright/scripts/prove-rule-check.sh` and `loomwright/scripts/run-pin-mutations.sh` (and `run-self-tests.sh` has an inline tree kill). Extracting it into a shared lib would modify files outside Touches, so `pr-claim.sh` keeps one private copy (reason: one-file rule of AC B10) and the extract is recorded as a follow-up risk. `test-pr-claim.sh` will pass 500 lines; it stays one file because Touches names one test file, and its legs are grouped by AC (Part A, then Part B).

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/pr-claim.sh"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "loomwright-claim v1 holder="}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "session_mismatch"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "renew-if-due"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_CLAIM_OWNERS"}
  - {kind: "file", path: "loomwright/scripts/test-pr-claim.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-pr-claim.sh", name: "hermetic-test-env.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/pr-claim-contract-v1.json"}
requires: []
lanes:
  - "loomwright/scripts/pr-claim.sh"
  - "loomwright/scripts/test-pr-claim.sh"
  - "loomwright/scripts/fixtures/pr-claim-contract-v1.json"
external_requires:
  - "gh CLI (stubbed in tests via PATH)"
  - "jq (time parse/format via todate/fromdateiso8601 so BSD and GNU date flags are never needed)"

# Subtask 2
provides:
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "orchestration send"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "loomwright-handoff v1"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_ORCA_CHECKOUT"}
  - {kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "claim_step_unavailable"}
  - {kind: "symbol", path: "loomwright/scripts/test-pr-claim.sh", name: "LOOMWRIGHT_CLAUDE_SETTINGS"}
  - {kind: "symbol", path: "loomwright/docs/vendor-coupling-manifest.json", name: "loomwright/scripts/pr-claim.sh"}
  - {kind: "file", path: "changelog.d/pr-claim-helper.md"}
  - {kind: "file", path: "docs/evidence/pr-claim-live.md"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/pr-claim.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/scripts/pr-claim.sh", name: "LOOMWRIGHT_CLAIM_OWNERS"}
  - {from: "1", kind: "file", path: "loomwright/scripts/test-pr-claim.sh"}
lanes:
  - "loomwright/scripts/pr-claim.sh"
  - "loomwright/scripts/test-pr-claim.sh"
  - "loomwright/docs/vendor-coupling-manifest.json"
  - "changelog.d/pr-claim-helper.md"
  - "docs/evidence/pr-claim-live.md"
external_requires:
  - "Orca CLI (`orca`, or $ORCA_CLI_COMMAND) — runtime-optional; stubbed in tests"
  - "loomwright-orca checkout with compiled cli/lib/cli/src/claim-step.js (PR #7 a1de67b or later) + node — runtime-optional; stubbed in tests"
  - "vikashruhilgit/studio-sandbox throwaway PR and a throwaway Orca bot — live Validation 2 only"
```

## Parallelism Analysis

### Dependency Graph
```
Subtask 1 ──→ Subtask 2
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/pr-claim.sh`, `loomwright/scripts/test-pr-claim.sh` | YES (ordered by `requires`) |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/error-handling/SKILL.md` |

Repo idioms to reuse (not skills): the first executable line of `test-pr-claim.sh` sources `hermetic-test-env.sh` (`scripts/check-test-hermetic.sh` fails CI otherwise); the watchdog follows `prove-rule-check.sh`'s background-child + `kill_tree` idiom (`# TIMEOUT. No \`timeout(1)\` on stock macOS`); no `LC_ALL=C cmd` temporary locale assignment (`scripts/check-locale-prefix.sh` — write `env LC_ALL=C cmd`); no bare `mkdir` as a lock (`scripts/check-mkdir-lock.sh`).

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the helper and its test exceed one worker's context | MEDIUM | `context-bound` split into two sequential subtasks sharing the two files; #2 re-verifies #1's provides still resolve after its edits |
| Feasibility (Phase 2.5): Validation 2 needs a throwaway Orca bot the worker may not be able to create | HIGH | B12 lets the evidence file record what ran and name the missing precondition without a PASS line; the `/automate` validation gate then parks for the owner instead of a fabricated PASS |
| Feasibility (Phase 2.5): two files outside the item's Touches — `loomwright/docs/vendor-coupling-manifest.json` (CI fails CLOSED on a new `.claude/` reference in a core script with no allowance) and `docs/evidence/pr-claim-live.md` (required by Validation 2's own evidence line) | MEDIUM | Raised once at Phase 6 (`LP-SCOPE`); both are mechanical consequences of the requirement, not new scope |
| Prior churn (postmortem ledger): `loomwright/docs/vendor-coupling-manifest.json` — 62 prior PRs, `self_heal_churn` and `drain_churn` recurring, `self_heal_miss` present | HIGH | Measure the allowance with the gate itself (`bash scripts/check-vendor-coupling.sh`), never hand-type it; write a new one-line reason; run `scripts/test-check-vendor-coupling.sh` |
| Portability: `date` flags differ on BSD vs GNU (macOS-green ≠ CI-green) | MEDIUM | Do lease arithmetic in epoch seconds via `jq` (`now`, `todate`, `fromdateiso8601`), never `date -v`/`date -d` |
| Tests leaking to real GitHub, the real user settings file or a real Orca bot | HIGH | PATH stubs for `gh`, `hostname`, `node`; `ORCA_CLI_COMMAND` to a stub; `LOOMWRIGHT_CLAUDE_SETTINGS` to a fixture; the "no `gh` on PATH" leg builds a minimal PATH dir of symlinks (bash, jq, coreutils) without `gh` |
| Watchdog test flakiness / leaked child holding stdout (seen before in this repo) | MEDIUM | The sleep stub writes its PID to a marker file; the leg asserts that PID is gone with `wait_for_pid_gone` from `loomwright/scripts/wait-lib.sh`; no `pgrep -f` on the test's own command text |
| Inherited env (`LOOMWRIGHT_CLAIM_HOLDER`, `LOOMWRIGHT_ORCA_*`, `ORCA_CLI_COMMAND`) turning OFF-path legs into false passes | MEDIUM | Each leg starts from `env -u` of every claim/Orca variable |
| A fourth private copy of `kill_tree` | LOW | Follow-up: extract the watchdog into a shared `loomwright/scripts/*-lib.sh` with the three existing copies (out of this item's Touches) |
| Design note `loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` is not on main yet; it lives as 5 commits (`5e1e802..731e7b1`) on local branch `vikashruhilgit/loomwright-orca-pr-claim` | LOW | The coordinator cherry-picks those commits onto the feature branch (see `## Scope widening`); workers never author it. Read it with `git show vikashruhilgit/loomwright-orca-pr-claim:loomwright/docs/SPIKES/ORCA_PR_CLAIM_DESIGN.md` if a detail is unclear |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound
- **Release:** `bash scripts/check-version-bump.sh` passes (the PR carries `changelog.d/pr-claim-helper.md`, `<!-- bump: minor -->`)

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-11-29-pr-claim-01-helper.md
```


## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-11-29T09:30:07Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1034
- **Branch:** feature/pr-claim-01-helper
- **Files changed:** 7
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 2
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added pr-claim.sh (CLAIM.md v1 take/renew/renew-if-due/assert/release/holder/session-check plus the release --parked HANDOFF.md §5 park), its stub-driven test suite (234 checks), parity fixture, vendor-coupling allowances, changelog fragment and evidence file. All three review rounds decided PASS with no HIGH/BLOCKING finding; the loop escalated because the round-3 test-only fix (5248ea2, no-jq leg discrimination) was not re-reviewed and the owner-accepted private kill_tree copy stays a follow-up. Live Validation 2 not run (publish guard denied the throwaway PR; no throwaway Orca bot without the owner) — evidence file has no PASS line. Ground truth 2/2 pass; risk classification high_risk (content + size).

## Not verified
- **Live GitHub writes (take/renew/release on a real PR)** — only read-only assert probed on studio-sandbox; live round trip is B12's (subtask 1)
- **Linux CI jq fromdateiso8601 and regex behaviour** — macOS jq 1.7.1 only (subtask 1)
- **release --parked handover=done handoff=sent to a live Orca bot** — no throwaway bot; orca bot create needs the owner (subtask 2)
- **Live take / held / renew / release --parked on a real sandbox PR** — publish guard denied opening the throwaway PR (automate_run_unrun) (subtask 2)
- **Orca panel shows the claim while held** — needs the owner's Orca window (subtask 2)
- **claim-guard checkout is at a1de67b or later** — git must not run in the checkout (subtask 2)
