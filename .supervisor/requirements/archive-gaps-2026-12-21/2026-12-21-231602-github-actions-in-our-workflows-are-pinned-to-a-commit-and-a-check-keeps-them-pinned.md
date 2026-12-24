# GitHub Actions in our workflows are pinned to a commit, and a check keeps them pinned

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1304

**As the** owner of a public repo whose CI holds Claude credentials,
**I want** every action our workflows run to be pinned to a full commit SHA, every job to declare the least token permission it needs, and the `@claude` workflow to start only for people with write access,
**so that** a moved tag or a stranger's comment can't run changed code with our secrets, and the hardening can't quietly slip back.

## Acceptance Criteria

**Happy path:**
- [ ] Given `.github/workflows/*.yml`, then every `uses:` that names a remote action is `owner/repo[/path]@<40-hex SHA>` followed by a `# v<version>` comment (today `actions/checkout@v7`, `actions/checkout@v4`, `actions/setup-node@v7`, `actions/upload-artifact@v7` and `actions/download-artifact@v7` are tag-pinned).
- [ ] Given `ci.yml`, then it declares `permissions:` explicitly (top level `contents: read`, and a job that needs more declares only that job's extra scope).
- [ ] Given `claude.yml`, when a comment, review or issue mentions `@claude`, then the job runs only when the author's association is `OWNER`, `MEMBER` or `COLLABORATOR`; any other author's mention does not start it.
- [ ] Given a static check run in CI's `static` job and in `ci-local.sh`'s early set, when any workflow has a `uses:` pinned to a tag or branch, then the check fails and names the file, line and action.

**Edge cases:**
- [ ] Given a local action (`uses: ./…`) or a `docker://…@sha256:…` reference, then the check accepts it.
- [ ] Given a SHA-pinned `uses:` with no `# v…` comment, then the check fails with a message asking for the version comment.
- [ ] Given the check's own test, then it covers a tag pin, a branch pin, a SHA pin with and without comment, and a local action.

**Error scenarios:**
- [ ] Given a workflow file the check cannot parse or read, then the check fails (never passes silently).

## Non-goals
- Automated SHA bumps (Dependabot or Renovate) — a later story.
- Changing which events trigger the workflows, the review prompt, or the auth fallback order.
- Hardening the workflows of other repos (Studio, loomwright-site).

## Owner decisions
- 2026-12-21 (/product-owner session): picked the market-watch P1 "SHA-pin all actions, explicit write-actor guard on '@claude' workflows, least-privilege tokens, plus a check so it stays that way" for this batch.

## Priority: MVP
**Rationale:** Market-watch P1 since 12 Nov; the repo is public and its CI holds the Claude OAuth token and API key.

## Assumptions
- `anthropics/claude-code-action` is already SHA-pinned in both Claude workflows; it stays at its current SHA.
- The SHA for each action is the commit its current tag points to today, so behaviour does not change.

## Dependencies
- Depends on: none
- Blocks: none

## Risks
- This PR edits `claude-code-review.yml`, so `claude-code-action` skips its own review on this PR and still shows green (CLAUDE.md machine-level lesson). Review evidence for this PR must come from Phase 4.5 / a human, and the next PR that doesn't touch that file confirms the review still posts.
- A wrong SHA breaks CI on merge; the `ci` required check on this PR's own run catches it.

## Validation (must pass before merge)
1. **Static — the new check and its test pass:** the check's test passes and the check passes on the edited workflows; `bash scripts/ci-local.sh --affected` passes.
2. **Static — CI on this PR:** the `ci` check is green with the pinned actions.
3. **Running system — the review still posts:** on the next PR after merge that doesn't touch `claude-code-review.yml`, `gh pr view <n> --json comments,reviews` shows a `claude[bot]` review comment.

## Depends on
none

## Touches
.github/workflows/ci.yml
.github/workflows/claude.yml
.github/workflows/claude-code-review.yml
scripts/check-workflow-pins.sh
scripts/test-check-workflow-pins.sh
scripts/ci-local.sh

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-24T11:53:33Z
- **Brief:** .supervisor/jobs/done/2026-12-24-pin-workflow-actions-to-sha.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1304
