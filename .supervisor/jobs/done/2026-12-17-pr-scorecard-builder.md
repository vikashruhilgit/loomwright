# Supervisor Job: PR scorecard — a hand-run builder that posts one comment, edits it in place, and opens with a one-line internal header

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L4
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-approved/10-pr-scorecard-builder-single-comment-upsert-with-header-line.md
- **Base commit:** ef8f708b29e569e0963a40222cc9c8f3e1100059

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2 + `jq` + `gh`, the same stack as every `loomwright/scripts/*.sh`; no new dependency. |
| 2 | Dependency Availability | GO | Every reader exists at base: `classify-risk.sh`, `drain-rounds.sh`, `read-token-ledger.sh`, `run-root.sh`, `classify-bot-review.sh`, `build-capabilities.sh`, `hermetic-test-env.sh`; `session_end.pr_url` (read by `build-insights.sh`), the `pr_created` event (`hook-dispatch-on-pr-create.sh`), and the gate park line `parked awaiting_merge $PR — gate-eval $gl` (`automate-next-step.sh`). |
| 3 | Architecture Fit | CAUTION | The requirement's `/verify` source (`.supervisor/verify/<run>/evidence.jsonl` + `summary.md`) was removed from Loomwright on 2026-11-20 (qa-split 11b2/12, `5dcde30b`); Selvedge's run folders (`.selvedge/runs/<id>/`, `runs.jsonl`) record no branch and no head SHA. Owner decided 2026-12-17 (LP-CLARIFY): keep the `/verify` row and header slot, always `unavailable (no PR-attributable verify source)`, no reader built. |
| 4 | Scope vs Supervisor Capability | CAUTION | One cohesive new script plus a large suite and fixtures: well over 800 changed lines, so it splits `context-bound` into builder then suite (never `build` from `post`). |
| 5 | Hard Blockers | GO | None. Name `pr-scorecard` / `PR_SCORECARD` / `loomwright:pr-scorecard` is free at base (`git grep` returns nothing). |

**Overall Verdict:** CAUTION

## Task
**Goal:** Add `loomwright/scripts/pr-scorecard.sh` with a read-only `build <pr_url>` that renders one PR scorecard card (marker line, one-line internal/advisory header, six signal rows, a `PR_SCORECARD` `schema_version: 1` machine block) from signals Loomwright already records, and a `post <pr_url>` that upserts exactly one comment by the current `gh` identity, fail-SAFE, with a `.supervisor/config.json` off-switch.

**Problem Statement:**
The owner reviewing a Loomwright-opened PR needs one card of the signals Loomwright already records (merge-gate outcome, risk class, rubric, `/verify`, review rounds, tokens) because today each lives in a different local file and none reaches the PR.
Currently, judging a PR means opening run files, session logs and drain ledgers by hand. This costs review time and invites reading a stray signal as a merge decision.
Success looks like one PR comment, edited in place on every later `post`, whose first visible line is an internal, advisory header that states facts already in the card and never a score or a merge decision.

**Naming.** This is the **PR scorecard**. It is not the **feature scorecard** (`loomwright/scripts/build-feature-scorecard.sh`, `loomwright/docs/feature-scorecard.json`, `/insights` §"Feature scorecard", `/propose --from-scorecard`), which scores the plugin's own optional features and is never posted on a PR. Prose, the schema heading, the marker and the script name all say "PR scorecard" or `pr-scorecard`, never bare "scorecard". The schema doc carries this paragraph.

**Rows (six, fixed order: merge gate, risk class, rubric, `/verify`, review rounds, tokens).** Each row has a `status`: `available`, `not_run`, `not_evaluated`, `unavailable (<reason>)`, `stale`, or a signal-specific state named below. A missing or unreadable signal is never shown as `0`, `false`, `pass` or blank.
- **Merge gate:** copies a recorded gate outcome line from an `/automate` run file's `## Progress` verbatim, only when the run file's own text ties the line to this PR (attribution rule written in the schema doc and tested; a bare `gate-eval: MERGE` names no PR and is never attributed). No attributable line ⇒ `not_evaluated`. An available gate row is always marked `head unpinned`, never `current` (no recorded gate line carries a head SHA). It never calls `gate-eval`, never runs `gh pr merge`, never evaluates, re-derives, lists or counts a gate condition; a pointer to the conditions names `skills/automate-loop/SKILL.md` §10 only.
- **Risk class:** runs `classify-risk.sh origin/<PR baseRefName> <PR live headRefOid>` (both from `gh pr view`), no `git fetch`; shows `high_risk` and `reasons` as printed, labelled as the classifier's output, never as a gate condition result. `null` ⇒ `unclassifiable` with the classifier's reason.
- **Rubric:** `N/M` from the joined `session_end.rubric_score`; `no rubric` when null; `unavailable (no session_end)` with no joined `session_end`.
- **`/verify`:** always `unavailable (no PR-attributable verify source)` (owner decision 2026-12-17, see Design decisions). No verify reader is built; the schema doc states why and the revisit condition. Additive within `schema_version: 1`.
- **Review rounds:** `heal_iterations` from the joined `session_end` and `rounds` from `drain-rounds.sh read <pr>` — two numbers, each with its own status; `{}` ⇒ `not_run`.
- **Tokens:** `TOTAL` and its four parts from `read-token-ledger.sh --session <id>`, summed over every joined session, with a coverage note naming what the ledger leaves out (main thread, CI-side review, detached drain sessions the join cannot see). `LEDGER_UNREADABLE=1` ⇒ `unavailable`; `EVENTS=0` or only `"proxy":true` lines ⇒ `not recorded`. No dollar figure, no estimate.
- **Join:** the newest `session_end` naming the PR supplies rubric and Phase 4.5 iterations; tokens sum over every joined session (`session_end.pr_url`, `pr_created` events, `/automate` run files' `session_id <id> (<item>)` Progress lines and `## Current`). Exact join order written in the schema doc.
- **Loomwright-opened check:** URL found in a joined `session_end.pr_url`, a `pr_created` event under `.supervisor/logs/`, or an `/automate` run file's `## Current` / `## Progress`; otherwise one `not_loomwright_pr` stderr line, no card, exit 0. `LOOMWRIGHT_HOST_MODE=1` ⇒ `host_mode_unsupported` the same way.
- **Root:** `.supervisor/` resolved as `read-token-ledger.sh` does (`run-root.sh`'s `lw_run_root`), with a `--root <dir>` override for tests.
- **Machine block:** `PR_SCORECARD` `schema_version: 1` — PR URL, build head SHA, build timestamp, one object per signal holding `status` plus value fields; built only with `jq --arg`/`--argjson`; placement (fenced JSON, HTML comment or `<details>`) pinned by the schema doc; no `header` field; additive-only within v1; the doc states a consumer must trust only a card authored by the identity that runs Loomwright.
- **Card layout:** line 1 `<!-- loomwright:pr-scorecard -->` (no leading whitespace); line 2 the header; then the rows (not collapsed) and the machine block.
- **Header line:** one line: the fixed label `Loomwright PR scorecard — internal, advisory, not a merge decision`, the short head SHA, then one token per signal in order merge gate, risk, rubric, `/verify`, review rounds (no tokens slot). Every token rendered from the machine block only. Non-`available` ⇒ status verbatim. Available ⇒ gate `MERGE` or `PARK: <reason code>` (reason up to its first space or `(`) plus `head unpinned`; risk `high` / `not high` / `unclassifiable`; rubric `N/M`; rounds the two numbers separately labelled. No slot ever left out. No aggregate (score, percentage, grade, rank, badge, image or link). One home for the order and token rule: a `### Header line` subsection of the schema doc; the builder's ordered list is the code copy.
- **`post`:** builds the card, then upserts: a comment whose first line is the marker AND authored by the current `gh` identity is edited in place (`gh api` PATCH on the issue comment); otherwise one is created. Another author's marker comment is never edited and never treated as the card. Two own cards ⇒ edit the oldest, create none, name the duplicate on stderr. Nothing is ever deleted. Fail-SAFE: every `gh` failure, unreadable signal, refusal or missing `jq` prints one stderr line and exits 0; no half-built card is posted. Off-switch `.supervisor/config.json` `pr_scorecard_post` (absent/`true` ⇒ on; `false` ⇒ no `gh` write call, stderr says posting is off; unreadable/malformed config ⇒ no post, named on stderr). `gh` resolved through `LOOMWRIGHT_GH_BIN` when set. Nothing calls `post` automatically; usage is `bash "<plugin root>/scripts/pr-scorecard.sh" post <pr_url>`.

## Design decisions
- decision: where the PR scorecard builder lives
  chosen: one new script `loomwright/scripts/pr-scorecard.sh` that calls the existing readers (`classify-risk.sh`, `drain-rounds.sh`, `read-token-ledger.sh`, `run-root.sh`) as subprocesses and owns only joining and rendering
  rejected: a new mode of `build-insights.sh` — blast radius no (it is a 500+-line read-only dashboard builder with its own golden suite; a `gh` write path there breaks its read-only contract), reversibility partial
  rejected: re-implementing the ledger / risk / drain parsing inline — fits the stack partial (a third copy of readers that already exist), test cost no (each reader's own suite would no longer cover the card)
  evidence: `git grep -n "pr-scorecard\|PR_SCORECARD"` → no hits at base; `read-token-ledger.sh` header "`read-token-ledger.sh --session <id>  [--root <checkout>]`"; `drain-rounds.sh` "`read  <pr>                 Prints the raw ledger JSON, or `{}` if absent.`"; the requirement names the script path and "One new script".
  revisit when: scorecard v1 item 2 (automatic posting) needs the builder from a hook or Phase 4.5, and a sourceable library form is wanted instead of a CLI.
  status: confirmed
- decision: the `/verify` row's source, given `.supervisor/verify/` no longer exists
  chosen: keep the row and its header slot, always `unavailable (no PR-attributable verify source)`, no reader
  rejected: build the reader for the retired `.supervisor/verify/` format as the requirement wrote it — blast radius partial, reversibility no (dead code over a format no producer writes since qa-split 11b2/12)
  rejected: read Selvedge's newest run — fits the stack no (Selvedge `run_start` carries `ts, run_id, plan_sha256, playwright_version, data_state, hooks_run, plan_time_actions, replay_of` and no branch or head SHA, so tying a run to a PR would be invented)
  rejected: drop the row — breaks the owner-approved six-row shape and slot order
  evidence: `git log -S"verify-helpers.sh" -- loomwright/scripts` → `5dcde30b refactor(qa): re-point Loomwright's remaining QA couplings to Selvedge (qa-split 12)` (2026-11-20); `selvedge/README.md` §run folder `.selvedge/runs/<run-id>/`; owner answer 2026-12-17 (LP-CLARIFY) "Keep slot, always unavailable".
  revisit when: Selvedge records the git branch or head SHA in `run_start` / `verdict.json` / its `runs.jsonl` run line; a later story then adds the reader additively within `schema_version: 1`.
  status: confirmed

## Acceptance Criteria

All cases live in `loomwright/scripts/test-pr-scorecard.sh` (fixtures under `loomwright/scripts/fixtures/pr-scorecard/`) unless another suite is named. The fixture tree is a `.supervisor/` holding a `session_end` with `pr_url`, a `pr_created` event, `token_ledger` lines, a drain-rounds ledger and an `/automate` run file. A stub `gh` (via `LOOMWRIGHT_GH_BIN`) serves the PR's `headRefOid`, `headRefName`, `baseRefName`, the current user and the comment list, and records every call. There is no network.

**Happy path**
- [ ] AC1 Given the full fixture (`session_end` with `rubric_score: "4/5"`, `heal_iterations: 2`; a drain ledger with `rounds: 3`; `token_ledger` lines for two sessions joined to the PR, e.g. a resumed run), when `pr-scorecard.sh build <url>` runs, then stdout has one row per signal (six) with rubric `4/5`, Phase 4.5 iterations `2`, drain rounds `3`, and a token TOTAL equal to the sum of `read-token-ledger.sh --session <id>`'s TOTAL over both joined sessions, and the exit code is 0.
- [ ] AC2 Given the same fixture with a git repo whose `origin/<base>` and head exist, when `build` runs, then the risk row's `high_risk` and `reasons` equal `classify-risk.sh origin/<base> <head>` run directly on the same refs (the suite compares the two outputs).
- [ ] AC3 Given a run file whose `## Progress` holds `<ts> parked awaiting_merge <url> — gate-eval PARK: rubric_unsatisfied`, when `build` runs, then the merge-gate row shows that line verbatim, is marked `head unpinned`, and is never marked `current`.
- [ ] AC4 Given any fixture — including one that also holds a legacy `.supervisor/verify/<run>/` dir (`run_start` with the PR head branch and live head, `run_end`, a `summary.md` counts row) and a `.selvedge/runs/<id>/verdict.json` — when `build` runs, then the `/verify` row's `status` is `unavailable (no PR-attributable verify source)`, its header slot shows that status verbatim, and neither the counts row nor `pass`, `0`, `current` or `not_run` appears for it; and `grep -F '.supervisor/verify'` and `grep -F '.selvedge'` on `pr-scorecard.sh` both return nothing, comments included (the explanation lives in the schema doc only).
- [ ] AC5 Given `build`'s machine block, when it is extracted and parsed with `jq`, then it is one object with `schema_version: 1`, the PR URL, the build head SHA, a build timestamp and one object per signal holding `status`, and `jq -e 'has("header") | not'` holds (the header is a rendering, never a field). Its field list equals the one in `loomwright/docs/result-schemas/pr-scorecard.md` (the suite reads that doc's field list).
- [ ] AC6 Given the full fixture, when `build` runs, then line 1 is the marker and line 2 equals the committed golden `fixtures/pr-scorecard/full/expected.header` byte for byte (the full fixture lives under `fixtures/pr-scorecard/full/`; the stub `gh` is `fixtures/pr-scorecard/stub-gh.sh`). In order, it holds the label, the short head SHA, `PARK: rubric_unsatisfied` with its `head unpinned` mark, `high`, `4/5`, the `/verify` slot `unavailable (no PR-attributable verify source)`, and `2` and `3` as the two round counts.
- [ ] AC7 Given the machine block, when the suite renders each signal's expected token from it using the schema doc's `### Header line` rule, then every header token matches. Given the builder's ordered signal list and the doc's ordered list, then they are equal; a fixture that reorders the builder list fails.
- [ ] AC8 Given no card exists, when `post <url>` runs with the stub `gh`, then exactly one comment is created whose first line is the marker and second line is the header. Given it then runs again after a signal changed, the same comment is edited in place, no second comment is created, and the header and rows show the new value.

**Edge cases**
- [ ] AC9 Given a PR with no attributable gate line, `rubric_score: null` and no drain ledger, when `build` runs, then the rows and header slots read `not_evaluated` (gate), `unavailable (no PR-attributable verify source)` (`/verify`), `no rubric` and `not_run` (drain rounds). Every slot is present, and none reads `MERGE`, `pass`, `0` or blank. Given a PR joined only through a `pr_created` event (no `session_end` names it), the rubric row and slot read `unavailable (no session_end)`, distinct from `no rubric`, and the Phase 4.5 iterations count reads `unavailable (no session_end)` too.
- [ ] AC10 Given a run file holding a gate line for a different PR only (including a bare `gate-eval: MERGE` that the run file does not tie to this PR), when `build` runs, then the gate row is `not_evaluated`, never the other PR's outcome.
- [ ] AC11 Given the builder's source and the stub `gh`, when the suite runs, then `grep -nE 'automate-helpers\.sh|automate-next-step\.sh|pr merge'` on `pr-scorecard.sh` returns nothing, comments included, and every `gate-eval` occurrence in it sits inside the gate-line matcher's pattern literal (the builder finds the line by `parked awaiting_merge` / `merge-parked` plus this PR's URL; `gate-eval` is never a command word), and the stub fails the test on any `pr merge` argv, any `gh pr edit`, or any PATCH to `…/pulls/<n>` (no PR title or body edit).
- [ ] AC12 Given `classify-risk.sh` returns `high_risk: null` (for example the head commit is absent locally), when `build` runs, then the risk row reads `unclassifiable` with the classifier's reason, and the header slot reads `unclassifiable`. Given `high_risk: false`, the slot reads `not high`, never `low` or `safe`.
- [ ] AC13 Given `read-token-ledger.sh` prints `LEDGER_UNREADABLE=1`, when `build` runs, then the token row reads `unavailable`, never `0`. Given a readable ledger with `EVENTS=0`, or only `"proxy":true` lines, the row reads `not recorded`, never `0 tokens`.
- [ ] AC14 Given a URL named by no `session_end`, no `pr_created` event and no run file, when `build` or `post` runs, then stderr holds `not_loomwright_pr`, nothing is printed or posted, and the exit code is 0. Given `LOOMWRIGHT_HOST_MODE=1`, the same happens with `host_mode_unsupported`.
- [ ] AC15 Given a marker comment authored by a different user, when `post` runs, then that comment is untouched, and the current user's own card is created or edited. Given two cards by the current user, the oldest is edited, none is created, the duplicate is named on stderr, and no delete call is made.
- [ ] AC16 Given a changed path with Markdown or HTML metacharacters (a backtick, `-->`, `](`, `![`) in the risk reasons, and a gate reason holding `-->`, `](`, `![`, a backtick and a newline, when `build` runs, then the marker stays the only first line, the header stays one line, the machine block still parses with `jq`, and no link, image or comment-close is produced.
- [ ] AC17 Given any fixture, when the header is checked, then it contains none of `%`, `/100`, `grade`, `score:` followed by a number, `![`, `http://`, `https://`, `certified`, `passed all` (case-insensitive), and it is one line.
- [ ] AC18 Given a card body with the header present, posted as a PR comment by a bot-shaped author with review-ish text, when `classify-bot-review.sh --verbose` classifies it, then it is dropped by the default marker filter (stderr `skip_marker_filtered 1`) and never counted as a finding, and the same body with `--skip-marker ''` classifies IN (mutation control proving the drop is the marker's) — a new case in `loomwright/scripts/test-classify-bot-review.sh`.

**Error scenarios**
- [ ] AC19 Given `gh` is missing, unauthenticated, or the create/edit call fails, when `post` runs, then it prints one stderr line naming the failure and exits 0.
- [ ] AC20 Given `jq` is missing, when `build` or `post` runs, then it prints one stderr line, prints no card or header, posts nothing, and exits 0.
- [ ] AC21 Given `.supervisor/config.json` holds `"pr_scorecard_post": false`, when `post` runs, then no `gh` write call is recorded and stderr says posting is off. Given a malformed config, the same happens with stderr naming the malformed config.
- [ ] AC22 Given mutation copies of the script (a missing signal rendered as `0` or `pass`; a non-`available` header slot dropped; an aggregate number added; `post` always creating a new comment), when the suite runs each, then at least one case fails per mutation.

**Contract and repo gates**
- [ ] AC23 Given `loomwright/docs/RESULT_SCHEMAS.md`, when read, then it has a `## PR_SCORECARD` heading followed by `See [result-schemas/pr-scorecard.md](result-schemas/pr-scorecard.md).`, placed before `## Cited sub-section anchors`; `bash loomwright/scripts/test-result-schemas-split.sh` passes; and `bash loomwright/scripts/build-capabilities.sh --check` exits 0 with the regenerated `loomwright/capabilities.json` listing `PR_SCORECARD` at `schema_version` 1.
- [ ] AC24 Given `loomwright/docs/result-schemas/pr-scorecard.md`, when read, then it holds the Naming paragraph, the field list, the machine-block placement, the gate attribution rule, the session join order, the `### Header line` subsection, the `pr_scorecard_post` key, the trust-only-the-Loomwright-identity rule, and the `/verify` `unavailable` reason with its revisit condition (Selvedge recording branch or head SHA).
- [ ] AC25 Given the PR's diff, when `git diff --name-only <base>...HEAD` is listed, then it holds no `README.md`, `loomwright/README.md`, `.claude-plugin/` or `loomwright/.claude-plugin/` path; it adds one `changelog.d/pr-scorecard-builder.md` fragment describing the mechanism only (no score, pass rate or outcome claim); it never hand-edits `plugin.json`, `marketplace.json` or `CHANGELOG.md`; and `bash scripts/check-version-bump.sh` passes.
- [ ] AC26 Given the branch, when `bash scripts/ci-local.sh --affected` runs, then it passes (hermetic-test, vendor-coupling, doc-currency, citation-drift and prompt-history gates included), and `bash loomwright/scripts/test-pr-scorecard.sh` and `bash loomwright/scripts/test-classify-bot-review.sh` each end `RESULT: N passed, 0 failed`.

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

## Owner decisions (this session)
- 2026-12-17 (owner, Launch Pad LP-CLARIFY in lane L4 of `automate-2026-12-17-202218`): the requirement's `/verify` source (`.supervisor/verify/<run>/evidence.jsonl` + `summary.md`) no longer exists (removed 2026-11-20, qa-split 11b2/12, `5dcde30b`), and Selvedge runs carry no branch or head SHA. Asked "How should the /verify row be planned?" with options keep-slot-always-unavailable / read-the-retired-format / drop-the-row / stop-and-re-scope; the owner answered **"Keep slot, always unavailable"**. The requirement's three verify ACs (byte-for-byte counts row, stale, incomplete) are replaced by AC4; AC6 and AC9 carry the new slot value. The requirement file itself is not edited by this run.

## Non-goals
- Automatic posting from Phase 4.5, the drain's terminal result or `/automate`'s gate step (scorecard v1 item 2, deferred).
- Any row whose source is not built: mandate status, credentials and connectors, replay score history, plugin pin — and, per the 2026-12-17 owner decision, any `/verify` reader (legacy `.supervisor/verify/` or Selvedge).
- Any public claim: no README, marketplace or plugin `description`, docs page, badge, release note, PR title or PR body asserting a score, pass rate or quality level.
- Invoking, changing or re-deriving `gate-eval`, its conditions, order or park reasons; touching the sole `gh pr merge --squash` executor; any gating effect. The card changes no `heal_decision`, blocks nothing and merges nothing.
- A per-condition gate table; changing `automate-next-step.sh` to record the gate's head SHA.
- A composite "PR score", or any new signal, measurement, estimate or dollar figure.
- Lane and wave PRs beyond rendering their missing signals `unavailable`; host mode beyond the `host_mode_unsupported` refusal.
- A slash command, a hook, or a Studio-side reader.
- Posting on PRs Loomwright did not open.
- Any change to the feature scorecard (`build-feature-scorecard.sh`, `feature-scorecard.json`, `propose-scorecard.sh`) or to the existing append-only marker comments (`dismissed`, `clean`, red-team advisory).

## Touched-file invariants

> Grounded at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`loomwright/scripts/test-classify-bot-review.sh`** — keep: its first executable line stays the hermetic source `. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/hermetic-test-env.sh"` (pinned by `scripts/check-test-hermetic.sh`), and the run still ends `echo "RESULT: $pass passed, $fail failed"`; reuse: the suite's own `ok()` / `no()` counters and `$TMP`, and machine-contract cases pass `--verbose` (header: `cases 1-27 assert the machine`) — the new case follows the case-23/24 pattern (`skip_marker_filtered 1` on stderr, then the `--skip-marker ''` mutation control) rather than a new harness; mirror: the classifier's default prefix `SKIP_MARKER_PREFIX="<!-- loomwright:"` in `loomwright/scripts/classify-bot-review.sh` (no code change to the classifier); pinned by: case 29's goldens under `fixtures/terse-output/classify-bot-review/` stay byte-identical (the new case adds no golden), and the header's `# Covers:` list gains the new case number.
- **`loomwright/docs/RESULT_SCHEMAS.md`** — keep: the index form, one heading then one pointer line `See [result-schemas/<x>.md](result-schemas/<x>.md).`, parsed by `build-capabilities.sh` (`^See \[result-schemas\/`) and checked by `loomwright/scripts/test-result-schemas-split.sh` checks A–F; the new heading sits before the trailing `## Cited sub-section anchors` block; the split file `result-schemas/pr-scorecard.md` starts with the same `## PR_SCORECARD` heading and holds exactly one top-level `## ` heading (check B — `Header line` is a `###`), and writes its version as `schema_version: 1` (`build-capabilities.sh`: "write it as \`schema_version: N\`"); mirror: committed prose that cites the header rule cites `docs/result-schemas/pr-scorecard.md` §"Header line", never `RESULT_SCHEMAS.md §"Header line"` (check F would require an anchors-table row).
- **`loomwright/capabilities.json`** — keep: generated only, never hand-edited; regenerate with `bash loomwright/scripts/build-capabilities.sh` and prove with `--check`; pinned by: CI's `build-capabilities.sh --check` step; the new `result_schemas[]` entry appears as `"name": "PR_SCORECARD"` with `"schema_version": 1` in the generator's own order.
- **New files (`pr-scorecard.sh`, `test-pr-scorecard.sh`, fixtures, schema doc)** — keep: no token from `loomwright/docs/vendor-coupling-manifest.json`'s `token_classes` (e.g. `CLAUDE_PLUGIN_ROOT`, `.claude/`, `claude -p`, `"opus"`), so `scripts/check-vendor-coupling.sh` stays green with no manifest edit — the usage line says `<plugin root>`; reuse: `run-root.sh`'s `lw_run_root` for the root (as `read-token-ledger.sh`: `if . "$(dirname "${BASH_SOURCE[0]:-$0}")/run-root.sh"`), `"${LOOMWRIGHT_GH_BIN:-gh}"` as `review-heal-next-step.sh` does (`rh_gh() { rh_read_retry "${LOOMWRIGHT_GH_BIN:-gh}"`); the own-author check copies `loomwright/scripts/pr-postmortem-gather.sh` (`api user --jq '.login'`, compared with `ascii_downcase`) — an unreadable login treats every comment as someone else's and fails SAFE (one stderr line, no create, no edit); mirror: `drain-rounds.sh` reads the CWD-relative `DIR=".supervisor/drain-rounds"`, so the builder runs it from the resolved root (`cd` in a subshell); the gate park line shape `parked awaiting_merge $PR — gate-eval $gl` from `automate-next-step.sh`; the `pr_created` shape `{event:"pr_created",ts:$ts,url:$url,session_id:$sid}` from `hook-dispatch-on-pr-create.sh`; bash 3.2 (no `mapfile`, no `timeout`, no `sed -i`, `shopt -s nullglob` around globs, no `"${empty[@]}"` under `set -u`).

## Closed enumerations touched

> Sibling grep at base `ef8f708b29e569e0963a40222cc9c8f3e1100059`: `git grep -nF 'SETUP_STATUS_JSON' -- . ':!CHANGELOG.md'` → 4 hits in 4 files; `git grep -nF 'setup-status-json' -- . ':!CHANGELOG.md'` → 5 hits in 4 files.

- **`PR_SCORECARD`** (sibling: `SETUP_STATUS_JSON`) — must be named in:
  - `loomwright/docs/RESULT_SCHEMAS.md` — the schema index (`## SETUP_STATUS_JSON` + its `See [result-schemas/setup-status-json.md]` line) — extend.
  - `loomwright/capabilities.json` — `result_schemas[]` (`"name": "SETUP_STATUS_JSON"`) — extend, by regeneration only.
  - `loomwright/docs/result-schemas/setup-status-json.md` — the sibling's own split file — no change: the new schema gets its own CREATE `result-schemas/pr-scorecard.md`.
  - `loomwright/docs/command-parts/setup/dashboard.md` — prose about `setup-status.sh` — no change: not a list of schemas.
  - `loomwright/docs/result-schemas/schema-versioning.md` — `### Version History` log — no change: a dated history, not a closed list, and outside the requirement's Touches (siblings such as `SETUP_STATUS_JSON` have an entry by convention; the new schema's first version is recorded in its own doc and the changelog fragment instead — a follow-up may add the entry).
  - `loomwright/docs/vendor-coupling-manifest.json` — per-file vendor-token allowances — no change: the new files carry no manifest token (Touched-file invariants).

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `loomwright/scripts/test-classify-bot-review.sh` — new PR scorecard card case (`skip_marker_filtered 1`) | flip `SKIP_MARKER_PREFIX="<!-- loomwright:"` → `SKIP_MARKER_PREFIX="<!-- loomwright-x:"` in `loomwright/scripts/classify-bot-review.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — golden header (AC6) | the builder's ordered signal list with `/verify` and `risk` swapped in `loomwright/scripts/pr-scorecard.sh` (AC7's reorder fixture) |
| `loomwright/scripts/test-pr-scorecard.sh` — missing signal never `0` (AC9/AC13) | the `not_run` drain-rounds status rendered as `0` in `loomwright/scripts/pr-scorecard.sh` (AC22 mutation copy) |
| `loomwright/scripts/test-pr-scorecard.sh` — upsert edits in place (AC8/AC15) | `post` always taking the create branch in `loomwright/scripts/pr-scorecard.sh` (AC22 mutation copy) |
| `loomwright/scripts/test-pr-scorecard.sh` — no aggregate (AC17) | an extra `score: N/6` token appended to the header in `loomwright/scripts/pr-scorecard.sh` (AC22 mutation copy) |
| `loomwright/scripts/test-pr-scorecard.sh` — gate attribution (AC10) | the attribution test dropped so any `gate-eval` line in `## Progress` is used, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — token TOTAL equals the ledger (AC1) | TOTAL taken from the first joined session only instead of summed over every joined session, in `loomwright/scripts/pr-scorecard.sh` (the full fixture joins two sessions) |
| `loomwright/scripts/test-pr-scorecard.sh` — risk equals the classifier (AC2) | the risk row built from a fixed `{"high_risk":false,"reasons":[]}` instead of the `classify-risk.sh` output, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — gate `head unpinned`, never `current` (AC3) | the available gate row's mark set to `current` in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — tokens never `0` (AC13) | `LEDGER_UNREADABLE=1` rendered as TOTAL `0` with status `available`; separately, `EVENTS=0` rendered as `0 tokens`, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — `/verify` always unavailable (AC4) | the `/verify` row's status set to `not_run` instead of `unavailable (no PR-attributable verify source)` in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — no merge / no PR edit (AC11) | a `"$GH" pr edit "$PR_URL" --body x` call added to `post` in `loomwright/scripts/pr-scorecard.sh` (the stub must fail the run) |
| `loomwright/scripts/test-pr-scorecard.sh` — risk mapping (AC12) | `high_risk: false` rendered as `low` (and `null` as `not high`) in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — refusals (AC14) | the Loomwright-opened check skipped so a non-Loomwright URL falls through to `build`; separately, the `LOOMWRIGHT_HOST_MODE` test removed, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — own author only (AC15) | the author comparison dropped before the PATCH branch, so another user's marker comment is edited, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — two own cards (AC15) | the newest instead of the oldest own card chosen for the PATCH in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — hostile text (AC16) | the machine block built by string concatenation (`printf '{"reason":"%s"}'`) instead of `jq --arg` in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — fail-SAFE (AC19/AC20) | `exit 1` on a failed `gh api` create call (and on missing `jq`) in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — off-switch (AC21) | the `pr_scorecard_post` `false` value read as on (`.pr_scorecard_post // true`); separately, a malformed config falling through to posting, in `loomwright/scripts/pr-scorecard.sh` |
| `loomwright/scripts/test-pr-scorecard.sh` — field list = doc (AC5) | one signal object key (e.g. `status` → `state`) renamed in `loomwright/scripts/pr-scorecard.sh` |

Only the first row is machine-applicable at base (`flip` on a literal that exists today). Every other row mutates code this brief creates, so it cannot quote a base literal: `scripts/run-pin-mutations.sh` reads those rows `unverified`, and the Phase 4.5 reviewer applies them by hand (its D1 fallback). Subtask 2 implements the AC22 set as mutation copies inside the suite, so those rows are also proven by the suite itself.

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| builder + contract | `loomwright/docs/RESULT_SCHEMAS.md` (150); `loomwright/capabilities.json` (2512 — generated by `build-capabilities.sh`, never hand-edited) | `loomwright/scripts/pr-scorecard.sh` (the one home for join + render + upsert); `loomwright/docs/result-schemas/pr-scorecard.md` (the one home for the field list and the Header line rule); `changelog.d/pr-scorecard-builder.md` | HIGH |
| suite | `loomwright/scripts/test-classify-bot-review.sh` (576 — the classifier's sole suite; one case appended, the requirement names it) | `loomwright/scripts/test-pr-scorecard.sh` (the one home for every PR scorecard case); `loomwright/scripts/fixtures/pr-scorecard/` (fixture tree + stub `gh` + `expected.header` goldens) | HIGH |

> **Validator-owned surfaces:** `build-capabilities.sh --check` owns `loomwright/capabilities.json` (in the map); `test-result-schemas-split.sh` owns the `RESULT_SCHEMAS.md` index + split dir (in the map); `check-doc-currency.sh` scans `loomwright/docs/` — files scanned by the validator may need updates if any count claim is touched (none planned).

**Module layout:** `pr-scorecard.sh` and `test-pr-scorecard.sh` will likely pass 500 lines each; both are new CREATE modules with one responsibility each (the requirement fixes "one new script"); shared reading stays in the existing readers it calls. No helper is copied: root, ledger, risk and drain reads are subprocess calls to their existing owners. If the suite grows past one worker's read, fixture builders may move to `fixtures/pr-scorecard/lib.sh` (inside the same lane).

**Total estimated files:** 3 modify + 5 create

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Builder, upsert and the `PR_SCORECARD` contract | AC1–AC17, AC19–AC21, AC23–AC25 (behaviour; proven by #2's suite) | 2 modify, 3 create | `skills/error-handling/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |
| 2 | PR scorecard suite, fixtures, mutation cases and the classifier case | AC1–AC22, AC26 (tests) | 1 modify, 2 create (+ fixes in #1's files) | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` | BLOCKED (by #1) |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "loomwright/scripts/pr-scorecard.sh"}
  - {kind: "file", path: "loomwright/docs/result-schemas/pr-scorecard.md"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/pr-scorecard.md", name: "## PR_SCORECARD"}
  - {kind: "symbol", path: "loomwright/docs/result-schemas/pr-scorecard.md", name: "### Header line"}
  - {kind: "symbol", path: "loomwright/docs/RESULT_SCHEMAS.md", name: "## PR_SCORECARD"}
  - {kind: "symbol", path: "loomwright/capabilities.json", name: "PR_SCORECARD"}
  - {kind: "file", path: "changelog.d/pr-scorecard-builder.md"}
requires: []
lanes:
  - "loomwright/scripts/pr-scorecard.sh"
  - "loomwright/docs/result-schemas/pr-scorecard.md"
  - "loomwright/docs/RESULT_SCHEMAS.md"
  - "loomwright/capabilities.json"
  - "changelog.d/pr-scorecard-builder.md"
external_requires:
  - "gh CLI (stubbed in tests via LOOMWRIGHT_GH_BIN)"
  - "jq"

# Subtask 2
provides:
  - {kind: "file", path: "loomwright/scripts/test-pr-scorecard.sh"}
  - {kind: "file", path: "loomwright/scripts/fixtures/pr-scorecard/full/expected.header"}
  - {kind: "file", path: "loomwright/scripts/fixtures/pr-scorecard/stub-gh.sh"}
  - {kind: "symbol", path: "loomwright/scripts/test-classify-bot-review.sh", name: "loomwright:pr-scorecard"}
requires:
  - {from: "1", kind: "file", path: "loomwright/scripts/pr-scorecard.sh"}
  - {from: "1", kind: "symbol", path: "loomwright/docs/result-schemas/pr-scorecard.md", name: "### Header line"}
lanes:
  - "loomwright/scripts/test-pr-scorecard.sh"
  - "loomwright/scripts/fixtures/pr-scorecard/**"
  - "loomwright/scripts/test-classify-bot-review.sh"
  - "loomwright/scripts/pr-scorecard.sh"
  - "loomwright/docs/result-schemas/pr-scorecard.md"
external_requires:
  - "jq"
```

Subtask 2's lanes include #1's script and schema doc on purpose: it runs after #1 (reachable in the `requires` DAG, so the share is legal) and fixes any defect its suite surfaces. After an edit there it re-verifies #1's provides still resolve (`### Header line`, `## PR_SCORECARD`).

## Context Pack

### Pack 1
- check: bash loomwright/scripts/build-capabilities.sh --check && bash loomwright/scripts/test-result-schemas-split.sh
- loomwright/scripts/read-token-ledger.sh:236-250 — root resolution via `run-root.sh` and the fail-SAFE all-zero `LEDGER_UNREADABLE=1` line to mirror
- loomwright/scripts/classify-risk.sh:1-30 — usage `classify-risk.sh <base_ref> <head_ref> [--root <dir>]`, read-only, exit 0
- loomwright/scripts/drain-rounds.sh:30-50 — `read <pr>` prints the ledger or `{}`; CWD-relative ledger dir
- loomwright/scripts/hook-dispatch-on-pr-create.sh:180-217 — the `pr_created` event shape and host-mode note
- loomwright/scripts/automate-next-step.sh:5615-5626 — the `parked awaiting_merge $PR — gate-eval $gl` line the gate row copies
- loomwright/scripts/review-heal-next-step.sh:414-415 — the `LOOMWRIGHT_GH_BIN` idiom
- loomwright/scripts/build-capabilities.sh:366-397 — how the schema index and `schema_version` are parsed
- loomwright/docs/RESULT_SCHEMAS.md:126-150 — the index tail and the `## Cited sub-section anchors` block the new heading precedes
- loomwright/docs/result-schemas/machine-health-json.md:1-12 — a recent script-output schema doc to mirror in shape

### Pack 2
- check: bash loomwright/scripts/test-pr-scorecard.sh && bash loomwright/scripts/test-classify-bot-review.sh
- loomwright/scripts/test-classify-bot-review.sh:66-79 — hermetic source line, `ok()`/`no()` helpers, jq-missing skip
- loomwright/scripts/test-classify-bot-review.sh:441-475 — cases 23–24, the marker-drop + `--skip-marker ''` mutation-control pattern to copy
- loomwright/scripts/test-classify-bot-review.sh:560-576 — the last case and the `RESULT:` line the new case goes before
- loomwright/scripts/hermetic-test-env.sh:1-40 — what the hermetic helper scrubs and shims

## Parallelism Analysis

### Dependency Graph
```
Subtask 2 ──→ Subtask 1
```

### File Overlap Matrix

| Group A | Group B | Overlapping Files | Serialize? |
|---------|---------|-------------------|------------|
| Subtask 1 | Subtask 2 | `loomwright/scripts/pr-scorecard.sh`, `loomwright/docs/result-schemas/pr-scorecard.md` (fix-only in #2) | YES |

### Batch Plan
- **Batch 1:** Subtask 1
- **Batch 2:** Subtask 2 (after Subtask 1)
- **Recommended workers:** 1
- **Estimated batches:** 2

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/error-handling/SKILL.md`, `skills/quality-checklist/SKILL.md` |
| 2 | `skills/unit-testing/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Feasibility (Phase 2.5): the requirement's `/verify` source no longer exists (qa-split 11b2/12) and Selvedge runs carry no branch/head | MEDIUM | Owner decision 2026-12-17: the row is always `unavailable (no PR-attributable verify source)`; AC4 pins it and greps that no verify reader exists; the schema doc names the revisit condition. |
| Feasibility (Phase 2.5): size — one script plus a large suite exceeds one worker's context | HIGH | `context-bound` split builder → suite; the cut if it still overruns is the tokens row (its coverage note and proxy handling), never `build` from `post`. |
| The card is read as merge-ready | HIGH | Header label "not a merge decision"; a missing gate reads `not_evaluated`; an available gate line is always `head unpinned`; a non-`MERGE` row never reads as a pass (AC3, AC9, AC17). |
| A second gate implementation creeps in | HIGH | AC11 grep + stub-`gh` refusals, AC2's direct classifier comparison, and the rule that the gate row links `skills/automate-loop/SKILL.md` §10 without listing or counting conditions. |
| Header drifts from the rows | MEDIUM | Tokens render from the machine block only; AC7 re-renders them and checks the doc's order equals the builder's. |
| Hostile text in a public comment (file names, gate reasons) | HIGH | `jq --arg`-built JSON only; AC16's hostile fixture (backtick, `-->`, `](`, `![`, newline). |
| PR scorecard confused with the feature scorecard | LOW | `pr-scorecard` / `PR_SCORECARD` naming everywhere; Naming paragraph in the schema doc. |
| Repo gates a new script can trip: `check-test-hermetic.sh`, `check-vendor-coupling.sh`, `build-capabilities.sh --check`, `test-result-schemas-split.sh` check F, `check-mkdir-lock.sh` if a lock is taken, bash 3.2 portability | MEDIUM | Touched-file invariants list each; AC23 and AC26 run them. No lock is planned. |
| A comment on a public repo is publicly readable | MEDIUM | Header states only facts already in the card, labelled internal and advisory; `pr_scorecard_post: false` off-switch; malformed config means no post (AC21). |
| Requirement Validation step 6 (one card edited in place on a real PR, then dropped by the next drain's classifier pass) is an outward write on a public PR | MEDIUM | Not run by a worker: it is the owner's hand step after the suite is green. The stubbed AC8/AC15/AC18 cover the same behaviour offline. |
| Lane PR in a parallel wave | LOW | The PR carries only `changelog.d/pr-scorecard-builder.md`; no version bump in the lane (AC25: `bash scripts/check-version-bump.sh` passes). |

## Configuration
- **Workers:** 1
- **Mode:** sequential
- **Estimated batches:** 2
- **Base Branch:** main
- **Split reason:** context-bound

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-17-pr-scorecard-builder.md
```

**Before merge (owner, outside this run):** the requirement's Validation 6 — on a real Loomwright-opened PR, run `pr-scorecard.sh post <url>`, change one signal, run it again, confirm exactly one comment whose first visible line is the header, edited in place, and dropped by the next drain's `classify-bot-review.sh` pass. No worker posts to a live PR.

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-18T04:14:59Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1235
- **Branch:** feature/pr-scorecard-builder
- **Files changed:** 13
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** Added hand-run `pr-scorecard.sh build|post` (six-row advisory card, jq-built PR_SCORECARD v1 block, fail-SAFE own-comment upsert, `pr_scorecard_post` off-switch), its schema doc, index entry, regenerated capabilities, changelog fragment, a 62-case suite with stub gh and mutation copies, and a classifier marker-drop case. Three heal rounds fixed 6 findings (autolink/emphasis/GH-N escaping, writer-shape pin, untested branches, a red pipefail CI gate, hostile-fixture quote/backslash gap); final-fix verification left 1 MEDIUM: md() leaves a raw backslash so `GH\-12` still renders as an issue reference (doc overclaims).

## Not verified
- **post against a real GitHub PR (create, then edit in place)** — outward write on a public PR; the owner's Validation 6 hand step; only a stub gh was used (subtask 1)
- **GitHub rendering of the card** — no live render observed; only the raw Markdown text was checked (subtask 1)
- **test-pr-scorecard.sh suite** — written by subtask 2; behaviour checked in subtask 1 only by a scratch scenario matrix (subtask 1)
- **card posted on a real GitHub PR** — stub gh only; bare URLs in a recorded gate line may autolink (subtask 2)
- **the suite on Linux CI** — run only on macOS here (subtask 2)
