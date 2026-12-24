# Supervisor Job: Pin every GitHub Action in our workflows to a commit SHA, declare least-privilege tokens, guard `@claude` to write-access authors, and add a CI check that keeps the pins

## Environment
- **Project:** ~/studio-work/loomwright-lanes/automate-2026-12-17-202218/L29
- **CLAUDE.md:** ✓ Found (fresh)
- **Git:** clean (0 files), branch: main
- **GitHub CLI:** ✓ Authenticated
- **Blockers:** 0 | **Warnings:** 0
- **Source requirement:** .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231602-github-actions-in-our-workflows-are-pinned-to-a-commit-and-a-check-keeps-them-pinned.md
- **Base commit:** c9a13ca824c56f081e3c4d3d21ffe421d7c92470

## Feasibility

| # | Check | Verdict | Detail |
|---|-------|---------|--------|
| 1 | Tech Stack Compatibility | GO | Bash 3.2-safe CI gate + GitHub Actions YAML — the repo's own `scripts/check-*.sh` + `scripts/test-check-*.sh` idiom (e.g. `scripts/check-mkdir-lock.sh`) |
| 2 | Dependency Availability | GO | No new dependency. Every SHA was resolved read-only on 2026-12-24 via `gh api repos/<o>/<r>/git/ref/tags/<tag>` (all lightweight commit tags) |
| 3 | Architecture Fit | GO | `scripts/ci-local.sh` derives its gates and early set from `ci.yml`'s `bash scripts/<gate>.sh` lines, so one ci.yml step puts the check in both CI's `static` job and ci-local's early set |
| 4 | Scope vs Supervisor Capability | GO | 3 modify + 3 create, well under the single-agent bound |
| 5 | Hard Blockers | CAUTION | Needs one file outside the item's Touches: the required `changelog.d/` fragment (recorded under `## Scope widening`). `.github/workflows/` is a gate-config surface for `classify-risk.sh --owner-policy`, so the trusted merge gate always parks this PR for the owner to merge |

**Overall Verdict:** CAUTION

## Task
**Goal:** Every remote `uses:` in `.github/workflows/*.yml` is pinned to a 40-hex commit SHA with a `# v<version>` comment, `ci.yml` declares `permissions: contents: read`, `claude.yml` starts only for `OWNER`/`MEMBER`/`COLLABORATOR` authors, and a new fail-closed static check `scripts/check-workflow-pins.sh` (with its test) runs in CI's `static` job and in `ci-local.sh`'s early set.

**Problem Statement:**
The owner of this public repo, whose CI holds the Claude OAuth token and API key, needs every action pinned and every token scoped because a moved tag or a stranger's `@claude` comment could otherwise run changed code with those secrets.
Currently, `actions/checkout@v7` (ci.yml ×3, claude-code-review.yml ×1), `actions/checkout@v4` (claude.yml), `actions/setup-node@v7`, `actions/upload-artifact@v7` (×2) and `actions/download-artifact@v7` are tag-pinned; `ci.yml` has no `permissions:` block (it inherits the repo default token scope); and `claude.yml`'s `if:` checks only that the text contains `@claude`, never who wrote it. Nothing stops a tag pin from coming back.
Success looks like: `bash scripts/check-workflow-pins.sh` passes on the edited tree and fails (naming file, line and action) on any tag/branch pin, and `ci` is green on this PR with the pinned actions.

**Pinned SHAs (resolved 2026-12-24, `gh api repos/<o>/<r>/git/ref/tags/<tag>` then `git/matching-refs/tags/<tag>.` for the exact version; the SHA is what the current tag points to today, so behaviour does not change):**

| Action @ current tag | Commit SHA | Version comment |
|---|---|---|
| `actions/checkout@v7` | `3d3c42e5aac5ba805825da76410c181273ba90b1` | `# v7.0.1` |
| `actions/checkout@v4` | `11d5960a326750d5838078e36cf38b85af677262` | `# v4.4.0` |
| `actions/setup-node@v7` | `8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce` | `# v7.2.0` |
| `actions/upload-artifact@v7` | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` | `# v7.0.2` |
| `actions/download-artifact@v7` | `37930b1c2abaa49bbe596cd826c3c89aef350131` | `# v7.0.0` |

The worker re-resolves each with the same read-only `gh api` call before committing and stops if any differs (a tag moved since this brief).

## Design decisions
- decision: how the "actions stay SHA-pinned" rule is enforced
  chosen: a new repo gate `scripts/check-workflow-pins.sh` + `scripts/test-check-workflow-pins.sh`, in the shape of the sibling `scripts/check-mkdir-lock.sh` (bash 3.2-safe, `--root DIR`, `git ls-files` file list with a `find` fallback for fixture trees, fail CLOSED on zero files), wired as one `static`-job step in `ci.yml`
  rejected: GitHub's repository Actions policy "Require actions to be pinned to a full-length commit SHA" — blast radius no (a repo setting outside the diff, owner-only), test cost no (cannot run in `ci-local.sh` or a self-test), and it has no `# v<version>` comment rule; the owner may still turn it on as a second layer
  rejected: a third-party linter (`pinact`, `zizmor`, `actionlint`) — fits the CLAUDE.md stack no (Go/Rust binaries, not bash), already in the manifest no (a new CI download/install step), reversibility partial
  evidence: `scripts/check-mkdir-lock.sh` header (`usage: check-mkdir-lock.sh [--root DIR]`, "FAILS CLOSED (exit 1, naming every offender), including on zero files covered"); `scripts/ci-local.sh` header "a gate added to ci.yml is picked up automatically"; `grep -rn "pinact\|zizmor\|actionlint" .` → no hits
  revisit when: the owner adopts Dependabot/Renovate for action bumps (a later story) and its own pin rules make a repo gate redundant
  status: confirmed

## Acceptance Criteria

**Happy path:**
- [ ] AC1 — Given `.github/workflows/*.yml`, then every `uses:` that names a remote action is `owner/repo[/path]@<40-hex SHA>` followed by a `# v<version>` comment, using the SHAs in the table above (the two `anthropics/claude-code-action@cfc3eb22bfed5c26ef66e3223c982af27e4524de # v1.0.231` pins stay byte-identical).
- [ ] AC2 — Given `ci.yml`, then it declares `permissions:` explicitly: a top-level block `permissions:` / `  contents: read`; no job declares more, because none needs it (ci.yml makes no `gh`/`GITHUB_TOKEN` call; `upload-artifact`/`download-artifact` and the `setup-node` npm cache use the runner's own runtime token, not `GITHUB_TOKEN` scopes). A job that later needs more declares only that job's extra scope.
- [ ] AC3 — Given `claude.yml`, when a comment, review or issue mentions `@claude`, then the job runs only when the author's association is `OWNER`, `MEMBER` or `COLLABORATOR`: each of the four `if:` branches gains `contains(fromJSON('["OWNER","MEMBER","COLLABORATOR"]'), <assoc>)` with `<assoc>` = `github.event.comment.author_association` (issue_comment, pull_request_review_comment), `github.event.review.author_association` (pull_request_review), `github.event.issue.author_association` (issues); any other author's mention does not start it. The trigger events, the prompt and the auth fallback order are unchanged.
- [ ] AC4 — Given `scripts/check-workflow-pins.sh` run in CI's `static` job (a new step running `bash scripts/test-check-workflow-pins.sh` then `bash scripts/check-workflow-pins.sh`, exactly that text so `ci-local.sh` derives it) and therefore in `ci-local.sh`'s early set (`bash scripts/ci-local.sh --early --list` prints it as an `early:` entry), when any workflow has a `uses:` pinned to a tag or branch, then the check exits 1 and names the file, line and action (`<file>:<line>: <action ref>`).

**Edge cases:**
- [ ] AC5 — Given a local action (`uses: ./…`) or a `docker://…@sha256:<64-hex>` reference, then the check accepts it (a `docker://` ref without a `@sha256:` digest fails like a tag pin).
- [ ] AC6 — Given a SHA-pinned `uses:` with no `# v…` comment, then the check fails with a message asking for the `# v<version>` comment and naming the file and line.
- [ ] AC7 — Given the check's own test `scripts/test-check-workflow-pins.sh`, then it covers, one fact per case on fixture trees: a tag pin (red), a branch pin (red), a SHA pin with comment (green), a SHA pin without comment (red, version-comment message), a short/non-40-hex SHA (red), a local action (green), a docker digest (green), a docker tag (red), a quoted value (`uses: "a/b@<sha>" # v1`, green), a commented-out `# uses: a/b@v1` line (ignored); plus a real-tree control (the repo's own workflows pass) and a mutation control (a copy of the real tree with one real pin reverted to its tag fires on exactly that file and line).

**Error scenarios:**
- [ ] AC8 — Given a workflow file the check cannot read (missing, unreadable or binary), a `uses:` value it cannot parse (empty, no `@ref`, unbalanced quote), or zero workflow files under `--root`, then the check exits 1 with a message naming the cause — never passes silently. The test covers each of these three.

## House Rules
> Advisory house rules — subordinate to CLAUDE.md (on conflict, CLAUDE.md wins)
- A count or version claim lives in exactly ONE authoritative machine-readable place (plugin.json, hooks.json, or the agents/commands/skills directories themselves). Every other surface either derives it at read time or omits the number entirely — prose says 'see hooks.json', never restating a literal count (a literal here would itself become a live claim needing maintenance, which is the trap this rule names). A sync-checking CI gate is the LAST resort, kept only where a consumer genuinely needs a second static copy.
  - id: process-a-count-or-version-claim-lives-in-exactly-one-authoritative-machine-readable-place-plugin-json-hooks-json-or-the-agents-commands-skills-directories-themselves-every-other-surface-either-derives-it-at-read-time-or-omits-the-number-entirely-prose-says-see-hooks-json-never-restating-a-literal-count-a-literal-here-would-itself-become-a-live-claim-needing-maintenance-which-is-the-trap-this-rule-names-a-sync-checking-ci-gate-is-the-last-resort-kept-only-where-a-consumer-genuinely-needs-a-second-static-copy
  - enforcement: advisory
  - category: process
  - check (data only, NOT executed by this reader): (none)

(Applied here: the check and its PASS line print counts it computes at run time; no doc gains a restated count of pinned actions.)

## Scope widening
- `changelog.d/workflow-actions-sha-pinned.md` — outside the item's Touches; every non-selvedge PR adds one `changelog.d/` fragment (`changelog.d/README.md`), and a lane PR in an N > 1 wave carries the fragment only, never a bump.
  - decision: pending-coordinator

## File Impact Map

| Group | Files to Modify (lines at base) | Files to Create | Confidence |
|-------|----------------|-----------------|------------|
| workflows | `.github/workflows/ci.yml` (395) — 7 pins, top-level `permissions:`, one new `static` step; `.github/workflows/claude.yml` (144) — 1 pin + the author guard; `.github/workflows/claude-code-review.yml` (561 — only the one `actions/checkout@v7` line is rewritten in place; no new responsibility lands in it) | — | HIGH |
| pin gate | — | `scripts/check-workflow-pins.sh` (the one home of the pin rule), `scripts/test-check-workflow-pins.sh` (its self-test) | HIGH |
| release | — | `changelog.d/workflow-actions-sha-pinned.md` (patch fragment) | HIGH |

**Verify-only, not modified:** `scripts/ci-local.sh` (949) — in the requirement's Touches because the check must be in its early set, but that set is derived from ci.yml (`grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?…` over ci.yml; header "a gate added to ci.yml is picked up automatically"), and `scripts/test-ci-local.sh` case (SD) already asserts "every static-job check-*.sh line of the real ci.yml … is an --affected early: entry". Edit it only if `bash scripts/ci-local.sh --early --list` does not list `scripts/check-workflow-pins.sh`.

> **Validator-owned surfaces:** the new check scans `.github/workflows/*.yml` and `*.yaml` (all three files are in the map). The sibling gates that scan new root scripts must also stay green on the two new files: `scripts/check-test-hermetic.sh` (the test's first executable line sources `loomwright/scripts/hermetic-test-env.sh`), `scripts/check-locale-prefix.sh` (`env LC_ALL=C cmd`, never `LC_ALL=C cmd`), `scripts/check-mkdir-lock.sh` (only `mkdir -p`), and `loomwright/scripts/test-citation-drift.sh` (no new bare `file:N` citation in committed prose/comments).

**Total estimated files:** 3 modify + 3 create

## Touched-file invariants

> Grounded at base `c9a13ca824c56f081e3c4d3d21ffe421d7c92470`. Every worker re-checks the entries for the files in its lanes before hand-back.

- **`.github/workflows/ci.yml`** — keep: exactly one job named `ci`, the aggregator, with `needs: [static, suite]` and `if: always()`, and its inline-run comment `Inline \`run:\` on purpose` (a `bash scripts/<x>.sh` line in the `ci` job would become a ci-local gate); keep the `  static:` job header at two-space indent and put the new `permissions:` block at column 0 between `on:` and `jobs:`, so job parsers keyed on `^  static:$` are unaffected; keep the step `- name: Aggregate static + every shard (fails closed)` byte-identical; reuse: the static-job gate-step idiom — a comment ending `No \`|| true\`: fail-CLOSED gate.` and a `run: |` with `bash scripts/test-check-mkdir-lock.sh` then `bash scripts/check-mkdir-lock.sh` (new step: `bash scripts/test-check-workflow-pins.sh` then `bash scripts/check-workflow-pins.sh`, no arguments, no `|| true`); mirror: `scripts/ci-local.sh` derives gates with `grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?` over this file, so the new lines must match that shape exactly; pinned by: `scripts/test-ci-local.sh` (`awk '/^  static:$/`, and `grep -q 'bash scripts/test-ci-local.sh'`), `loomwright/scripts/test-run-self-tests.sh` (`/- name: Aggregate static \+ every shard/`). Every `uses:` keeps its `with:` block unchanged — only the ref after `@` and the trailing comment change.
- **`.github/workflows/claude.yml`** — keep: the four event branches and their `contains(github.event.comment.body, '@claude')`-style text tests (trigger events are a non-goal), the job permissions including `id-token: write` and `actions: read # Required for Claude to read CI results on PRs`, the auth env lines `AUTH_FIRST:` / `AUTH_SECOND:` / `FIRST_READY:` / `SECOND_READY:` (fallback order is a non-goal), and both `uses: anthropics/claude-code-action@cfc3eb22bfed5c26ef66e3223c982af27e4524de # v1.0.231` lines byte-identical; the author guard is ANDed inside each branch's parentheses, never replacing the `@claude` test.
- **`.github/workflows/claude-code-review.yml`** — keep: `pull-requests: write`, `group: claude-review-${{ github.event.pull_request.number }}`, `types: [opened, synchronize, ready_for_review, reopened]`, both `anthropics/claude-code-action@cfc3eb22bfed5c26ef66e3223c982af27e4524de # v1.0.231` lines, and the review prompt's marker `execution: none — static review; this reviewer cannot run code in CI, so runtime behavior is NOT verified by this review.`; pinned by: `loomwright/scripts/test-classify-bot-review.sh` (`grep -qF -- "$MARKER27" "$WF27"`), `loomwright/scripts/test-execution-directive-seam.sh` (`WORKFLOW="$REPO_ROOT/.github/workflows/claude-code-review.yml"`). The only change is the one `actions/checkout@v7` line, rewritten in place (no line inserted, so no line number in the file moves).
- **`scripts/ci-local.sh`** (verify-only; edited only if `bash scripts/ci-local.sh --early --list` does not list `scripts/check-workflow-pins.sh`) — keep: the derivation line `grep -oE 'bash (scripts/[A-Za-z0-9_.-]+\.sh( --self-test)?` and the header claim `a gate added to ci.yml is picked up automatically` — the early set stays DERIVED from ci.yml, never hand-listed (header: `The early set is DERIVED, never hand-listed`), so a needed edit fixes the derivation, never adds a literal `check-workflow-pins` entry; keep its refusal `refusing to report green on zero gates`; pinned by: `scripts/test-ci-local.sh` (SD) `every static-job check-*.sh line of the real ci.yml`.

## Pin mutations

| Pin | Mutation (one line, applied to the code the pin protects) |
|-----|-------------------------------------------------------------|
| `scripts/test-check-workflow-pins.sh` — real-tree control (the repo's own workflows pass) and the CI step `bash scripts/check-workflow-pins.sh` | flip `actions/setup-node@8fccf151e3ba8038c300f83b40c8fd1e94f9c5ce # v7.2.0` → `actions/setup-node@v7` in `.github/workflows/ci.yml` |
| `scripts/test-check-workflow-pins.sh` — real-tree control, version-comment rule | flip `actions/download-artifact@37930b1c2abaa49bbe596cd826c3c89aef350131 # v7.0.0` → `actions/download-artifact@37930b1c2abaa49bbe596cd826c3c89aef350131` in `.github/workflows/ci.yml` |
| `scripts/test-check-workflow-pins.sh` — real-tree control over `claude.yml` | flip `actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0` → `actions/checkout@v4` in `.github/workflows/claude.yml` |
| `scripts/test-check-workflow-pins.sh` — local-action case (green) | in `scripts/check-workflow-pins.sh`, make the `./…` branch report an offender instead of accepting — the local-action case must turn red |
| `scripts/test-check-workflow-pins.sh` — zero-files case (red) | in `scripts/check-workflow-pins.sh`, delete the zero-files-covered exit-1 guard — the zero-files case must turn red |
| `scripts/test-check-workflow-pins.sh` — tag-pin case (red, `@v7`) | in `scripts/check-workflow-pins.sh`, make the remote-ref branch accept any non-empty ref after `@` — the tag-pin case must turn red |
| `scripts/test-check-workflow-pins.sh` — branch-pin case (red, `@main`) | the same mutation as the tag-pin row (any ref accepted) — the branch-pin case must turn red too |
| `scripts/test-check-workflow-pins.sh` — SHA-with-comment case (green) | in `scripts/check-workflow-pins.sh`, make the remote-ref branch report every ref, SHA or not — the SHA-with-comment case must turn red (proves the green case exercises the accept path, not a skip) |
| `scripts/test-check-workflow-pins.sh` — SHA-without-comment case (red, version-comment message) | in `scripts/check-workflow-pins.sh`, delete the `# v<version>` comment requirement — the case must turn red (stays green on the gate, so the test's expected-red fails) |
| `scripts/test-check-workflow-pins.sh` — short / non-40-hex SHA case (red) | in `scripts/check-workflow-pins.sh`, widen the SHA length test from exactly 40 hex to 7–40 hex — the short-SHA case must turn red |
| `scripts/test-check-workflow-pins.sh` — docker-digest case (green) | in `scripts/check-workflow-pins.sh`, make the `docker://` branch reject every docker ref — the docker-digest case must turn red |
| `scripts/test-check-workflow-pins.sh` — docker-tag case (red) | in `scripts/check-workflow-pins.sh`, accept a `docker://` ref without `@sha256:<64-hex>` — the docker-tag case must turn red |
| `scripts/test-check-workflow-pins.sh` — quoted-value case (green) | in `scripts/check-workflow-pins.sh`, stop stripping the surrounding `"`/`'` from the value — the quoted-value case must turn red |
| `scripts/test-check-workflow-pins.sh` — commented-out `# uses:` case (ignored) | in `scripts/check-workflow-pins.sh`, remove whatever excludes a whole-line `#` comment from the `uses:` scan (the comment skip, or the line-start anchor on `uses:` — the worker writes the scan so exactly one of them does it, and names it in a comment) — the commented-out case must turn red |
| `scripts/test-check-workflow-pins.sh` — mutation control on a copy of the real tree (one pin reverted to its tag fires on exactly that file and line) | in `scripts/check-workflow-pins.sh`, drop the `:<line>` from the offender line — the control's "names file and line" assertion must turn red |
| `scripts/test-check-workflow-pins.sh` — unreadable / binary file case (red) | in `scripts/check-workflow-pins.sh`, skip a file it cannot read instead of failing — the unreadable-file case must turn red |
| `scripts/test-check-workflow-pins.sh` — unparseable-value case (red: empty, no `@ref`, unbalanced quote) | in `scripts/check-workflow-pins.sh`, skip a `uses:` value it cannot parse instead of failing — the unparseable-value case must turn red |

The rows on `scripts/check-workflow-pins.sh` name behaviour, not literals (the script does not exist at base), so `scripts/run-pin-mutations.sh` reads them `unverified` and the Phase 4.5 reviewer applies them in a scratch copy (the D1 fallback); the three `.github/workflows/` rows are machine-applicable `flip` rows.

## Subtask Structure

| # | Title | Acceptance Criteria Subset | Est. Files (modify/create) | Skills | Status |
|---|-------|---------------------------|---------------------------|--------|--------|
| 1 | Pin workflow actions, scope tokens, guard `@claude`, add the pin check | all | 3 modify, 3 create | `skills/ci-cd/SKILL.md`, `skills/quality-checklist/SKILL.md` | LAUNCHABLE |

### Subtask Contracts

```yaml
# Subtask 1
provides:
  - {kind: "file", path: "scripts/check-workflow-pins.sh"}
  - {kind: "file", path: "scripts/test-check-workflow-pins.sh"}
  - {kind: "file", path: "changelog.d/workflow-actions-sha-pinned.md"}
  - {kind: "symbol", path: ".github/workflows/ci.yml", name: "bash scripts/check-workflow-pins.sh"}
  - {kind: "symbol", path: ".github/workflows/ci.yml", name: "contents: read"}
  - {kind: "symbol", path: ".github/workflows/claude.yml", name: "author_association"}
  - {kind: "symbol", path: ".github/workflows/claude-code-review.yml", name: "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1"}
requires: []
lanes:
  - ".github/workflows/ci.yml"
  - ".github/workflows/claude.yml"
  - ".github/workflows/claude-code-review.yml"
  - "scripts/check-workflow-pins.sh"
  - "scripts/test-check-workflow-pins.sh"
  - "scripts/ci-local.sh"
  - "changelog.d/workflow-actions-sha-pinned.md"
external_requires:
  - "gh CLI (read-only `gh api repos/<o>/<r>/git/ref/tags/<tag>`) to re-confirm each SHA before commit"
  - "GitHub Actions runners resolving the pinned SHAs on this PR's own `ci` run"
```

## Context Pack

### Pack 1
- check: bash scripts/test-check-workflow-pins.sh && bash scripts/check-workflow-pins.sh && bash scripts/ci-local.sh --affected
- .github/workflows/ci.yml:1-40 — `on:`/`jobs:` (where top-level `permissions:` goes), the first checkout pin, the gate-step idiom
- .github/workflows/ci.yml:118-125 — the `check-mkdir-lock` step to copy for the new gate step
- .github/workflows/ci.yml:246-300 — setup-node and upload-artifact pins
- .github/workflows/ci.yml:310-340 — the `suite` job: its checkout and second upload-artifact pins
- .github/workflows/ci.yml:340-365 — the `ci` aggregator: checkout + download-artifact pins
- .github/workflows/claude.yml:13-45 — the `if:` the author guard joins, and the checkout@v4 pin
- .github/workflows/claude-code-review.yml:255-258 — the one checkout@v7 pin
- scripts/check-mkdir-lock.sh:1-45 — the sibling gate shape: header, `--root`, `list_files`, fail-closed on zero files
- scripts/test-check-mkdir-lock.sh:1-40 — the sibling test shape: hermetic source line, fixture `tree`, `red`/`green` helpers
- scripts/ci-local.sh:644-670 — how ci.yml gate lines become ci-local gates (verify-only)

## Parallelism Analysis

single-agent (no fan-out)

### Batch Plan
- **Recommended workers:** 1

## Skill References

| Subtask | Skills |
|---------|--------|
| 1 | `skills/ci-cd/SKILL.md`, `skills/quality-checklist/SKILL.md` |

## Risk Assessment

| Risk | Impact | Mitigation |
|------|--------|------------|
| Needs a file outside the item's Touches (the `changelog.d/` fragment) — Feasibility (Phase 2.5) | MEDIUM | Recorded under `## Scope widening` with `decision: pending-coordinator` for the wave coordinator's re-gate |
| `.github/workflows/` is a gate-config surface (`classify-risk.sh` `GATE_CONFIG_ROOTONLY='.github/workflows/ …'`), so the `--auto-merge` gate parks this PR whatever else holds — Feasibility (Phase 2.5) | MEDIUM | Expected: the owner merges. Not a defect to heal around |
| This PR edits `claude-code-review.yml`, so `claude-code-action` skips its own review here and still shows green (CLAUDE.md machine-level lesson) | HIGH | Review evidence comes from Phase 4.5 and a human; never read the green `claude-review` check as a review. Requirement Validation 3 (a `claude[bot]` review on the next PR that does not touch that file) can only run after merge, so `/automate`'s validation gate will read it `unrun` at this PR's READY park — the owner verifies it after merge or waives it; no evidence file may claim it beforehand |
| A wrong SHA breaks CI on merge | MEDIUM | SHAs resolved read-only from each tag today and re-resolved by the worker before commit; this PR's own required `ci` run executes every pinned ci.yml action (claude.yml's checkout runs only on a `@claude` event — its SHA is checked by `gh api` only) |
| The author guard could block the owner's own `@claude` use | LOW | `OWNER` is in the allowed set; the repo owner's association on their own repo is `OWNER` |
| Line-based scan, not a full YAML parser: a `uses:`-shaped line inside a `run: |` block would be judged as a step reference | LOW | Accepted honest limit, stated in the script header; no current workflow has such a line (`grep -n "uses:" .github/workflows/*.yml` shows only step refs). Unparseable values fail closed (AC8) |
| Lines inserted into ci.yml / claude.yml shift any pinned `ci.yml:N`-style citation (project memory) | LOW | No such citation exists today (`grep -rnoE "(ci|claude)\.yml:[0-9]+"` → none); `test-citation-drift.sh` catches any; write anchors descriptively |

## Configuration
- **Workers:** 1
- **Mode:** single-agent
- **Estimated batches:** 1
- **Base Branch:** main

## Handoff
```
/supervisor job: .supervisor/jobs/pending/2026-12-24-pin-workflow-actions-to-sha.md
```

## Outcome
- **Status:** completed_with_escalation
- **Completed:** 2026-12-24T03:24:25Z
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1304
- **Branch:** feature/pin-workflow-actions-to-sha
- **Files changed:** 6
- **Heal loop ran:** true
- **Heal decision:** ESCALATED
- **Heal iterations:** 3
- **Heal reason:** max_iterations_reached
- **Heal remaining issues:** 1
- **Red team advisory:** disabled
- **Until-mergeable dispatched:** false
- **Test guard:** armed
- **Summary:** All 9 tag-pinned actions are pinned to commit SHAs with version comments, ci.yml declares contents: read, claude.yml checks author_association, and the new fail-closed scripts/check-workflow-pins.sh plus its self-test runs in CI's static job. Phase 4.5 fixed three findings (YAML key spellings, flow sequences, HIGH: git-quoted file names skipped silently). The final-fix verification left one MEDIUM unfixed: the new "listing failed" guard has no self-test case. Escalated for the owner. ci-read pending at the time.

## Not verified
- **.github/workflows/claude.yml @claude author guard** — runs only on a live GitHub comment/review/issue event; checked by YAML parse and review only (subtask 1)
- **check-workflow-pins.sh under mawk (ubuntu-latest awk)** — no mawk locally; this PR's ci run is the check (subtask 1)
- **ci.yml pinned actions and permissions: contents: read on a real runner** — needs this PR's GitHub ci run (subtask 1)
