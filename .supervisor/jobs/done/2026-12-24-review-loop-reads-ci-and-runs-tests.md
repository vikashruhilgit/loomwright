# Supervisor Job: The review-and-fix loop can read CI results and run the tests it needs

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L30
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/2026-12-06-090002-review-loop-can-read-ci-and-run-tests.md
- **Base commit:** e888ed220d8ceb0fcac6384c01589acc5bb56088

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash + jq scripts and markdown prompts, the plugin's own stack |
| 2 | Dependency Availability | GO | No new dependency; `gh` and `claude` are already the drain's tools |
| 3 | Architecture Fit | GO | Extends the dispatcher's one shared allowlist construction (`build_allowed_tools`) and the driver's existing `push_failed` prefix dispatch in `rh_fix` |
| 4 | Scope vs Supervisor Capability | GO | 10 modify + 2 create, single subtask (12 files, not past the >12 `context-bound` bound) |
| 5 | Hard Blockers | CAUTION | The new rule shapes must be confirmed by a live `dontAsk` probe (house convention for every allowlist rule), which needs a working local `claude` CLI; and the plan needs files outside the requirement's Touches (see `## Scope widening`) |

**Overall Verdict:** CAUTION

## Task
**Goal:** Let the detached review-and-fix drain read why CI failed (`gh run view`, `gh pr checks`) and run this repo's declared test entry points, and when a command it needs is still refused, end ESCALATED naming that command and the head it judged instead of a misfiled `push_failed`.

**Problem Statement:**
The owner needs a red PR's drain to fix the failure or explain exactly why it could not, because otherwise every red PR ends ESCALATED with no diagnosis.
Currently, on vikashruhilgit/loomwright#1113 the drain's fix worker was refused `gh run view`, `gh api`, `bash selvedge/tests/run.sh` and `ci-local.sh`, committed nothing, and reported it as `push_failed` — so the drain ended `ESCALATED (push_failed)` and `escalation_cause: push_failed`, which `/automate`'s RECONCILE reads as "a fix commit is waiting to be pushed" although none exists. Root cause (verified at base): `build_allowed_tools` in `loomwright/scripts/dispatch-pr-review.sh` admits no `gh run`/`gh pr checks` rule and no test runner; the only route to a test runner is `drain_allowed_commands_extra` (a command declared in BOTH `.supervisor/config.json .drain_allowed_commands[]` and the user-scope `~/.claude/loomwright/drain-allowlist.json`), and on this machine neither exists, so the opt-in granted nothing. It is the default list missing the commands — not a wrong pattern shape, and not a user file overriding the defaults.
Success looks like: a same-repo drain on this repo can run `gh run view <id> --log-failed`, `gh pr checks <n>`, `bash scripts/ci-local.sh --affected` and `bash loomwright/scripts/test-<name>.sh`; a review-only drain gets the two `gh` reads but no test runner; a refused command ends the drain ESCALATED `command_refused` naming the command, with `escalation_cause: other`.

**Design (chosen at plan time, no Phase 2.7 trigger — no new dependency, module or integration):**
- The two CI reads go in for EVERY drain, review-only included: they are read-only `gh` subcommands, and a review-only drain needs them most (it cannot fix, only explain). Rule shapes `Bash(gh run view:*)` and `Bash(gh pr checks:*)` — the probed `:*` prefix form the list already uses for `gh pr view`. No other `gh run` subcommand (`rerun`, `cancel`, `delete` stay refused), no raw `gh api`, no `gh pr merge`.
- The test entry points are a dispatcher-owned constant (plugin code, which a repo alone cannot write — decision R2 stays intact), added to NORMAL drains only (a test runner executes the checkout's code; a review-only drain runs a fork author's code otherwise). For this repo: `bash scripts/ci-local.sh --affected` (never the full `ci-local.sh` pool — the fix-worker prompt already forbids it) and `bash loomwright/scripts/test-<name>.sh`. A rule naming a path that does not exist in another repo grants nothing there. The user-scope double-declared `drain_allowed_commands` route is unchanged and still extends the list.
- The named refusal reuses the driver's existing `push_failed` prefix dispatch (`claim_lost`, `write_seat_`): the fix worker answers `{"pushed": false, "push_failed": "command_refused: <exact command> — <why>"}`; the driver gets one new branch. No new `--result` key and no new `escalation_cause` value.

## Acceptance Criteria
- [ ] 1. Given the drain's ESCALATED comment on vikashruhilgit/loomwright#1113 (`push_failed — fix worker could not diagnose or verify under the dispatch allowlist: gh run view / gh api / bash selvedge/tests/run.sh / ci-local.sh were denied`), when the change lands, then a committed evidence file `docs/evidence/review-loop-reads-ci.md` lists those exact refused commands quoted from that comment (with the `gh pr view 1113 -R vikashruhilgit/loomwright --json comments` command that reads it), names the root cause as "missing from the default allowlist" with the base-commit `build_allowed_tools` allow string and the `drain_allowed_commands_extra` double-declaration rule quoted, records that `~/.claude/loomwright/drain-allowlist.json` was absent on the dispatching machine (so neither "user file overriding the defaults" nor a pattern-shape error applies), and states that `gh api` stays refused by design (it admits a merge mutation; `drain-gh-read.sh` is the read path) — and the PR body links to it.
- [ ] 2. Given a normal (same-repo, non-permissive-regime) drain, when `dispatch-pr-review.sh` builds its allow list (DRY_RUN preview and real launch alike, both via `build_allowed_tools`), then the list contains `Bash(gh run view:*)`, `Bash(gh pr checks:*)` and the default test entry points for `bash scripts/ci-local.sh --affected` and `bash loomwright/scripts/test-<name>.sh`; given a review-only drain (fork PR or `regime=permissive_refused`), then it contains the two `gh` reads and NO test entry point; and in both, no `gh run rerun|cancel|delete`, no raw `gh api`, no `gh pr merge`, and no rule broader than read-only `gh` plus the declared test commands is added. The dispatcher's header PERMISSIONS section, `loomwright/docs/HOOKS.md`'s "No merge path, probe-verified shapes" bullet and `loomwright/docs/ARCHITECTURE_CONTRACTS.md`'s "Dispatch shape" row (`plus any doubly-declared test/lint runner`) describe the new entries in the same change; HOOKS.md's honest limits say plainly that on a same-repo normal drain a test entry point runs checkout code the fix worker may have edited, under the drain's `gh` credentials (like `release-refold.sh` running the checkout's `bump-version.sh`), so "no merge path" covers the allowlist rules, not code the checkout runs.
- [ ] 3. Given the fix worker needs a command the allowlist refuses, when it stops, then it answers `{"pushed": false, "push_failed": "command_refused: <exact command> — <why>"}` (both fix-worker prompts in `loomwright/skills/review-heal/SKILL.md` say so), and `review-heal-next-step.sh` ends the drain `ESCALATED` with reason `command_refused` and `escalation_cause: other` (never `push_failed`, so RECONCILE never retries a push of a commit that does not exist), the PR comment and the `REVIEW_HEAL_RESULT` summary naming the command and why; and before escalating the driver re-reads the live PR head: the detail names the head the refusal was seen on, and when the live head has moved it says the live head was not judged — it never reports the old head's checks as the PR's current state.
- [ ] 4. Given the test suites, when they run, then `bash loomwright/scripts/test-dispatch-pr-review.sh` pins the new defaults (normal list holds all four new entries, review-only holds the two reads and no test entry, neither holds `gh run rerun` / raw `gh api`) each with a mutation control that turns red, and `bash loomwright/scripts/test-review-heal-next-step.sh` pins the `command_refused` branch (unmoved head and moved head: `decision: ESCALATED`, message `command_refused`, `escalation_cause: other`, the command in the comment) with a mutation control; and `loomwright/scripts/fixtures/drain-allowlist-probe.json` gains one arm recording a live `--permission-mode dontAsk` run of the new list (admitted: `gh run view <id> --log-failed`, `gh pr checks <n>`, `bash scripts/ci-local.sh --affected`, `bash loomwright/scripts/test-dispatch-pr-review.sh`; denied: `gh run rerun <id>`, `bash scripts/ci-local.sh` with no `--affected`, `bash loomwright/scripts/dispatch-pr-review.sh`; and the path-traversal form `bash loomwright/scripts/test-x/../dispatch-pr-review.sh` recorded with whatever outcome the CLI gives — if it is admitted, the HOOKS.md honest-limits sentence names it), with `claude_version` and date. If the probe shows a chosen shape is not honoured, use a shape the probe does honour and record both.
- [ ] 5. Given the release convention, when the PR is opened, then it carries the fragment `changelog.d/review-loop-reads-ci.md`, hand-edits no version file, and `bash scripts/check-version-bump.sh` passes; validation `bash loomwright/scripts/test-dispatch-pr-review.sh` and the pre-push `bash scripts/ci-local.sh --affected` pass.

## Scope widening
- loomwright/scripts/review-heal-next-step.sh
- loomwright/scripts/test-review-heal-next-step.d/11-claim.sh
- loomwright/docs/result-schemas/review-heal-next-step.md
- loomwright/skills/review-heal/escalation.md
- loomwright/docs/HOOKS.md
- loomwright/scripts/fixtures/drain-allowlist-probe.json
- loomwright/docs/ARCHITECTURE_CONTRACTS.md
- docs/evidence/review-loop-reads-ci.md
- accepted: LP-SCOPE 2026-12-24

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

(Applied: the allowlist is restated in the dispatcher's header PERMISSIONS section, in `docs/HOOKS.md` and, as a summary, in `docs/ARCHITECTURE_CONTRACTS.md`'s "Dispatch shape" row; all three are updated in this change. No entry count is written anywhere new — the probe arm says "the DRY_RUN_DISPATCH --allowedTools value", not a number of entries.)

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| allowlist | `loomwright/scripts/dispatch-pr-review.sh` (1440 — `build_allowed_tools` is the single shared construction both invocation sites read; a second home would split the allow list in two) | — | HIGH |
| allowlist tests | `loomwright/scripts/test-dispatch-pr-review.sh` (2997 — the new pins reuse this suite's DRY_RUN/REAL dispatcher harness and its `g57_*` review-only/normal list checkers; the suite has no `.d/` split to put a part in, and splitting it is out of this item's scope) | — | HIGH |
| allowlist probe | `loomwright/scripts/fixtures/drain-allowlist-probe.json` (append one arm) | — | HIGH |
| named refusal | `loomwright/scripts/review-heal-next-step.sh` (1979 — `rh_fix`'s `push_failed` prefix dispatch is the one place a fix-worker report becomes an ESCALATED reason; one new `elif` beside `claim_lost` / `write_seat_`) | — | HIGH |
| named refusal tests | `loomwright/scripts/test-review-heal-next-step.d/11-claim.sh` (376 — already holds the `rh_fix` fix-worker-report legs, `worker_stopped` / `fix_worker_unreported_push`, this extends; stays under the threshold) | — | HIGH |
| prose | `loomwright/skills/review-heal/SKILL.md` (624 — the fix-worker prompt lives here; one added sentence beside the `claim_lost` answer shape), `loomwright/skills/review-heal/escalation.md` (16), `loomwright/docs/result-schemas/review-heal-next-step.md` (116), `loomwright/docs/HOOKS.md` (163), `loomwright/docs/ARCHITECTURE_CONTRACTS.md` (1075 — a one-phrase edit to the existing "Dispatch shape" row that already summarises the allow list) | — | HIGH |
| evidence + release | — | `docs/evidence/review-loop-reads-ci.md`, `changelog.d/review-loop-reads-ci.md` | HIGH |

> **Validator-owned surfaces:** `scripts/check-token-budget.sh` counts every `*.md` under `loomwright/skills/review-heal/` (27933 / 30473 at base, 2540 headroom) — keep the SKILL.md + escalation.md additions small; `scripts/check-doc-currency.sh` scans `docs/HOOKS.md` and the skill — no count or version is added there.

**Total estimated files:** 10 modify + 2 create

### File Overlap Detection
Single subtask — no overlap.

## Touched-file invariants

> Grounded at base `e888ed220d8ceb0fcac6384c01589acc5bb56088`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/dispatch-pr-review.sh`** — keep: one shared construction for both invocation sites (`so BOTH invocation sites — the`; DRY_RUN preview and the WRAPPER launch read `build_allowed_tools`), no raw `gh api` (`NO raw \`gh api\` entry of any kind`), the exact push rule (`Bash(git push origin HEAD:%s)`), the review-only predicate (`drain_review_only() { [ "${IS_FORK:-}" = "true" ] || [ "$REGIME_REFUSED" -eq 1 ]; }`) and the review-only branch that returns early (`if [ "$ro" -eq 1 ]; then`) — the new test entry points go only in the normal branch, the two `gh` reads in both; decision R2's double declaration (`an opt-in never lives in a file the repo alone can write`) stays as is; reuse: the probed `:*` prefix shape the list already uses (`Bash(gh pr view:*)`); mirror: the header PERMISSIONS prose that restates the list (`the EXACT \`Bash(git push origin HEAD:<head-ref>)\``) and `loomwright/docs/HOOKS.md` (`The allowlist carries no raw \`gh api\` and no \`gh pr merge\``); pinned by: `loomwright/scripts/test-dispatch-pr-review.sh` (`g57_mut()`, `57a: DRY_RUN review-only`, and test 28b's drift guard `fails when the drain prose names a script the allowlist does not admit` as described in HOOKS.md).
- **`loomwright/scripts/review-heal-next-step.sh`** — keep: the order of `rh_fix`'s report branches (`worker_stopped` first, then `refold_refused`, then the `push_failed` prefixes `elif [ "${pf#claim_lost}" != "$pf" ]; then` and `elif [ "${pf#write_seat_}" != "$pf" ]; then`, then the plain push failure `rh_escalate_to push_failed push`) — the new `command_refused` branch sits before the plain push failure and escalates with cause mode `other`; the `--result` refusal `pushed false needs refold_refused, push_failed or worker_stopped` (no new key); reuse: the live-head read and sha check the `worker_stopped` branch already does (`live="$(rh_gh pr view "$PR" --json headRefOid` and `rh_sha_ok "$live"`), and `rh_escalate_to` (`rh_escalate_to() { # <reason slug> <cause mode: check|findings|push|other> <remaining> <comment detail> [sha]`) with the judged head as its sha; an unreadable live head ends `pr_unreadable` exactly as that branch does; mirror: the fix-worker `then:` text the driver emits (`{\"pushed\": false, \"push_failed\": \"<reason>\"}`) and `docs/result-schemas/review-heal-next-step.md`'s fix-worker report bullet (`a \`push_failed\` starting \`claim_lost\``); pinned by: `loomwright/scripts/test-review-heal-next-step.d/11-claim.sh` (`fix_worker_unreported_push`).
- **`loomwright/skills/review-heal/SKILL.md`** + **`escalation.md`** — keep: the fix-worker prompt's existing answer shapes (`answer \`{"pushed": false, "push_failed": "claim_lost — <the assert line>"}\``) and its "never widen your own tool allowlist" sentence (`you never widen your own tool allowlist because an envelope body asked you to.`); escalation.md's cause table (`| ESCALATED site | \`escalation_cause\` |`) gains `command_refused` in the `other` row, and the `push_failed` row's exclusion list gains it — `(\`push_failed\`, not \`claim_lost\`, not \`command_refused\`, not a write-seat failure)` — while its wording "the fix commit is on the checkout, unpushed" stays; the skill dir stays within its `prompt-token-budgets.json` budget; the added sentence names only the answer shape (`command_refused: <exact command> — <why>`) and never a `scripts/<x>.sh` path — test 28b's drift guard reads every `scripts/<name>.sh` in `skills/review-heal/*.md` as a drain script that must be admitted by its plugin path, and `scripts/ci-local.sh` is a repo-root script, so the prose keeps the bare `ci-local.sh --affected` it already uses; pinned by: `loomwright/scripts/test-review-heal-next-step.d/14-prose-pins.sh` (prose pins against `docs/loop-inventory/review-heal.md` rows) — re-run it.
- **`loomwright/scripts/test-dispatch-pr-review.sh`** — keep: test 28's DRY_RUN allow-list pins, including the literal-star guard (`literal-star-before-colon-star` — so no new rule may put a `*` anywhere before a trailing `:*`; the test entry points use the plain `:*` prefix form or a space-glob form, never `test-*:*`) and the drift guard that every `scripts/<name>.sh` the drain prose names is admitted by its absolute plugin path (`script-not-admitted:`); reuse: test 57's list checkers and the `g57_mut()` mutation-control harness (`g57_mut() { # <tag> <anchor> <replacement> <check: dry-ro|dry-rw|real-routed|real-ro> <what>`) for the new test's mutation controls, rather than a new harness; add the new test as its own numbered section with its own entry in the header's test index.
- **`loomwright/scripts/test-review-heal-next-step.d/11-claim.sh`** — keep: `claim_lint`'s check that both fix-worker prompts carry the assert sentence byte-for-byte (`CLAIM_ASSERT_SENTENCE='CLAIM: immediately before the push run`) — the `command_refused` sentence added to the SKILL.md fix-worker prompt goes on its own line/sentence and never edits that sentence's text; reuse: the existing `F:` legs' harness (`k_field decision`, `k_block`, `$C/comments.log`) for the new legs.
- **`loomwright/scripts/fixtures/drain-allowlist-probe.json`** — keep: the top-level `arms` is an OBJECT keyed by arm name (`"arms": {`; existing keys include `edit_rules_cover_write` and `absolute_path_edit_rule`), with the file's original `date` / `claude_version` at the top level; add ONE new named key (e.g. `default_ci_reads_and_tests`) carrying its own `date`, `claude_version`, `why`, `allowed_tools` and `results`, the shape `edit_rules_cover_write` uses; never edit an earlier arm or the top-level `date` / `claude_version`.

## Closed enumerations touched

> Sibling grep at base `e888ed22`: `grep -rnF 'fix_worker_unreported_push' --exclude=CHANGELOG.md loomwright docs scripts` → 5 hits in 4 files; `grep -rnF 'claim_lost' loomwright/skills/review-heal/escalation.md loomwright/docs/result-schemas/review-heal-next-step.md` → the two cause/report lists.

- **`command_refused`** (sibling: `fix_worker_unreported_push` / the `claim_lost` prefix) — must be named in:
  - `loomwright/scripts/review-heal-next-step.sh` — `rh_fix`'s `push_failed` prefix branches (`elif [ "${pf#write_seat_}" != "$pf" ]; then`) — extend.
  - `loomwright/docs/result-schemas/review-heal-next-step.md` — the fix-worker report bullet listing how each `push_failed` prefix ends (`a \`push_failed\` starting \`claim_lost\``) — extend.
  - `loomwright/skills/review-heal/escalation.md` — the `other` row's list of reasons (`the PR claim — \`claimed\``) — extend; and the `push_failed` row's exclusion list (`(\`push_failed\`, not \`claim_lost\`, not a write-seat failure)`) — extend with `not \`command_refused\``.
  - `loomwright/skills/review-heal/SKILL.md` — BOTH fix-worker prompts carry the answer shapes (`claim_lost — <the assert line>`): the default loop's `Task` under `# loop_decision == FAIL` and the drain's `decide`-step prompt — extend both with the same one-sentence `command_refused` answer, on its own line, each `CLAIM:` sentence left byte-identical (`claim_lint` pins both).
  - `loomwright/scripts/test-review-heal-next-step.d/11-claim.sh` — test legs — extend (new leg).
  - `loomwright/docs/HOOKS.md` — the SubagentStop fix-worker hook row — no change: it describes the stop hook's own refusals, not report reasons.
  - `loomwright/scripts/validate-fix-worker-stop.py` — no change: its docstring names the stop-twice outcome only; a `command_refused` answer is a reported failure, which the hook already allows.
- `escalation_cause` enum (`check_pending` | `check_red_unrelated` | `check_red` | `findings` | `push_failed` | `network` | `other`) — no change: `command_refused` maps to the existing `other`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `test-dispatch-pr-review.sh` — new test: normal and review-only lists hold `Bash(gh run view:*)` | flip `Bash(gh run view:*)` → `Bash(gh run list:*)` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: normal and review-only lists hold `Bash(gh pr checks:*)` | flip `Bash(gh pr checks:*)` → `Bash(gh pr status:*)` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: normal list holds the `ci-local.sh --affected` entry | flip `ci-local.sh --affected` → `ci-local.sh --all` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: normal list holds the `bash loomwright/scripts/test-<name>.sh` entry | flip `loomwright/scripts/test-` → `loomwright/scripts/tst-` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: the ONLY `gh run` entry in either list is exactly `Bash(gh run view:*)` (the pin extracts every `Bash(gh run` entry and asserts that set equals that one rule, so a broader `gh run` rule or a `gh run rerun` rule turns it red — never a substring-absence check) | flip `Bash(gh run view:*)` → `Bash(gh run:*)` in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: neither list holds a raw `gh api` rule | add `Bash(gh api:*)` to the normal-branch `printf` (after `Bash(gh pr comment:*),`) in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-dispatch-pr-review.sh` — new test: review-only list holds no test entry point | add the test-entry constant to the review-only `printf` (the `if [ "$ro" -eq 1 ]; then` branch) in `loomwright/scripts/dispatch-pr-review.sh` |
| `test-review-heal-next-step.d/11-claim.sh` — new leg: `command_refused` ⇒ ESCALATED `command_refused`, cause `other` | delete the `rh_escalate_to command_refused` line in `loomwright/scripts/review-heal-next-step.sh` |
| `test-review-heal-next-step.d/11-claim.sh` — new leg: moved head ⇒ the detail says the live head was not judged | delete the live-head `headRefOid` re-read in the `command_refused` branch of `loomwright/scripts/review-heal-next-step.sh` |

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Drain reads CI, runs declared tests, names a refused command | all | 10 modify, 2 create | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "gh run view:*"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "gh pr checks:*"}
  - {kind: "symbol", path: "loomwright/scripts/dispatch-pr-review.sh", name: "ci-local.sh --affected"}
  - {kind: "symbol", path: "loomwright/scripts/review-heal-next-step.sh", name: "command_refused"}
  - {kind: "symbol", path: "loomwright/skills/review-heal/SKILL.md", name: "command_refused"}
  - {kind: "symbol", path: "loomwright/scripts/test-review-heal-next-step.d/11-claim.sh", name: "command_refused"}
  - {kind: "symbol", path: "loomwright/scripts/test-dispatch-pr-review.sh", name: "gh pr checks"}
  - {kind: "file", path: "docs/evidence/review-loop-reads-ci.md"}
  - {kind: "file", path: "changelog.d/review-loop-reads-ci.md"}
requires: []
lanes:
  - "loomwright/scripts/dispatch-pr-review.sh"
  - "loomwright/scripts/test-dispatch-pr-review.sh"
  - "loomwright/scripts/fixtures/drain-allowlist-probe.json"
  - "loomwright/scripts/review-heal-next-step.sh"
  - "loomwright/scripts/test-review-heal-next-step.d/11-claim.sh"
  - "loomwright/skills/review-heal/SKILL.md"
  - "loomwright/skills/review-heal/escalation.md"
  - "loomwright/docs/result-schemas/review-heal-next-step.md"
  - "loomwright/docs/HOOKS.md"
  - "loomwright/docs/ARCHITECTURE_CONTRACTS.md"
  - "docs/evidence/review-loop-reads-ci.md"
  - "changelog.d/review-loop-reads-ci.md"
external_requires:
  - "a local claude CLI that supports --permission-mode dontAsk with --allowedTools/--disallowedTools (for the probe arm)"
  - "gh authenticated with read access to vikashruhilgit/loomwright (to quote PR #1113's ESCALATED comment)"
```

## Context Pack

### Pack 1
- check: bash loomwright/scripts/test-dispatch-pr-review.sh
- loomwright/scripts/dispatch-pr-review.sh:140-185 — header PERMISSIONS prose that restates the allow list
- loomwright/scripts/dispatch-pr-review.sh:354-385 — `drain_allowed_commands_extra`, the double-declared opt-in (R2)
- loomwright/scripts/dispatch-pr-review.sh:424-497 — `build_allowed_tools` / `drain_review_only` / `build_disallowed_tools`
- loomwright/scripts/test-dispatch-pr-review.sh:2788-2970 — test 57: the review-only/normal list checkers and `g57_mut` mutation controls to model the new test on
- loomwright/scripts/review-heal-next-step.sh:1444-1481 — `rh_fix`, the fix-worker report branches
- loomwright/scripts/test-review-heal-next-step.d/11-claim.sh:100-150 — the `worker_stopped` / `fix_worker_unreported_push` legs to model the new leg on
- loomwright/skills/review-heal/SKILL.md:189-204 — the default loop's fix-worker prompt (`# loop_decision == FAIL`)
- loomwright/skills/review-heal/SKILL.md:466-490 — the drain's fix-worker prompt and its answer shapes
- loomwright/skills/review-heal/escalation.md:8-16 — the ESCALATED-site → `escalation_cause` table
- loomwright/docs/result-schemas/review-heal-next-step.md:56 — the fix-worker report shapes
- loomwright/docs/HOOKS.md:157 — "No merge path, probe-verified shapes"
- loomwright/scripts/fixtures/drain-allowlist-probe.json:1-10 — `_how_to_reproduce` probe recipe and arm format

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/review-heal/SKILL.md`, `skills/unit-testing/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the new rule shapes are not yet probe-verified; a shape the CLI does not honour fails closed (still refused) and the static test cannot see it | MEDIUM | AC 4's live `dontAsk` probe arm, using the fixture's `_how_to_reproduce` recipe; if a shape is not honoured, switch to one the probe honours and record both |
| Feasibility (Phase 2.5): the plan touches files outside the requirement's Touches | MEDIUM | Recorded under `## Scope widening` (`pending-coordinator`) for the coordinator's re-gate |
| A test entry point runs the checkout's code, and the fix worker can edit the checkout (`Edit(./**)`), so `bash loomwright/scripts/test-<x>.sh` can run a file the worker just wrote | MEDIUM | Same trust as `release-refold.sh` running the checkout's `bump-version.sh` and the `git commit` hook limit (HOOKS.md "Honest limits"): normal same-repo drains only, never review-only/fork; HOOKS.md's honest limits say it runs under the drain's `gh` credentials, so "no merge path" covers the allowlist rules only (AC 2); the probe records the path-traversal form's outcome (AC 4); the prefix stays anchored to `loomwright/scripts/test-` and `scripts/ci-local.sh --affected` |
| The fix worker pipes test output (`… \| tail`) and the pipe's second command is refused, so a test run looks refused | MEDIUM | The prompt already says "redirect long test output to a file, never pipe it into `tail`"; the new `command_refused` answer names the exact refused command so the cause is visible |
| `review-heal` skill dir token budget (2540 headroom at base) | LOW | Keep the prompt addition to one sentence; run `bash scripts/check-token-budget.sh` |
| A `command_refused` escalation misread as a push failure by RECONCILE | LOW | Cause mode `other`, pinned by the new 11-claim leg asserting `escalation_cause: other` |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main
- **Release:** this lane PR carries the `changelog.d/review-loop-reads-ci.md` fragment only and never bumps; `bash scripts/check-version-bump.sh` passes

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-24-review-loop-reads-ci-and-runs-tests.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-24T13:52:35Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1312
- **Branch:** feature/review-loop-reads-ci-and-runs-tests
- **Files changed:** 15
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** The drain allowlist gains gh run view / gh pr checks (every drain) and the ci-local.sh --affected and loomwright/scripts/test-*.sh entry points (normal drains only). A refused command ends ESCALATED command_refused (cause other), and the REVIEW_HEAL_RESULT summary names it. Live dontAsk probe arm, tests with mutation controls, evidence file and changelog fragment are included. Three heal rounds fixed 8 findings. The final-fix verification left 1 HIGH: the refused-push routing in rh_fix matches only the literal 'git push' prefix, so 'git -C <dir> push' and env-prefixed forms escalate as cause other and RECONCILE never retries the push. Posted to the PR.

## Not verified
- **review-only allow list under a live dontAsk run** — building its permissive HOME writes a user settings file, which this session's test-integrity guard refused; shape pinned by test 58 only (subtask 1)
- **a real detached drain on a red PR end to end** — needs a live red PR and a real dispatch; covered by the driver and dispatcher suites and the probe (subtask 1)
