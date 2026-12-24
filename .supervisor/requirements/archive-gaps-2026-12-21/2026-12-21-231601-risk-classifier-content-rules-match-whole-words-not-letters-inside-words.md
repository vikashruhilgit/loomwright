# The risk classifier's content rules match whole words, not letters inside other words

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1305

**As the** owner running `/automate` with the trusted-merge gate,
**I want** the risk classifier's security/financial content rules to fire on code that handles credentials, and not on prose words that happen to contain `auth` or `token`,
**so that** small PRs stop being parked as high risk because a changelog line says "Authority", and the parks that remain are real.

## Acceptance Criteria

**Happy path:**
- [ ] Given a diff whose only changed line is a `changelog.d/` line containing "Authority", when `classify-risk.sh` runs, then it reports no `content:` reason for `*auth*` (and `high_risk` is not set by that line).
- [ ] Given a diff whose changed code lines contain `AUTH_TOKEN`, `authToken`, `authenticate(`, `authorization`, `oauth`, `OAuth2`, `x-auth-header`, `access_token`, `csrfToken`, `client_secret` or `payments`, when the classifier runs, then each still produces a `content:` reason for its class-(a) pattern.
- [ ] Given the class-(a) content patterns, then a test table pins both lists: tokens that MUST match (the list above at least) and tokens that MUST NOT (at least `Authority`, `author`, `authored`, `Authorship`, `secretary`), and the test fails if either list changes behaviour.

**Edge cases:**
- [ ] Given a changed path that matches a class-(a) path glob (for example `src/auth/handler.ts` or `docs/authority.md`), when the classifier runs, then the `path:` reason is unchanged from today — only content matching changes.
- [ ] Given a project `.agent/risk.json` with `content[]` words, when the classifier runs, then those project words match exactly as they do today.
- [ ] Given the class-(b) workflow words and the size class, when the classifier runs, then their behaviour is unchanged.

**Error scenarios / invariants:**
- [ ] Given any diff, then the classifier still has NO exclude list, NO flag, NO config key and NO path that skips content matching: changelog, docs and evidence lines are matched by the same whole-word rule as code (CLAUDE.md §"Failure-Mode Invariants", condition 6 has no override).
- [ ] Given the classifier cannot read the diff, then it still reports `unclassifiable` exactly as today (fail-closed unchanged).
- [ ] The `reasons[]` line format (`content: N changed line(s) matched <pattern>`) is unchanged.

## Non-goals
- Excluding or down-weighting changelog, docs or evidence files (rejected: it would be an exclude list on a gate with no override).
- Changing path rules, class (b), the size class or `.agent/risk.json` semantics.
- Changing the `reasons[]` format (naming file and line in the reason is left for a later story).

## Owner decisions
- 2026-12-21 (/product-owner session): whole-word / identifier matching only, with every file still in scope — no file exclusions, so the no-exclude invariant holds.

## Priority: MVP
**Rationale:** Market-watch P1 and open issue #1069. Nearly every recent PR parks on this, so the auto-merge gate is unusable in practice.

## Assumptions
- Defect evidence: observed — issue #1069: PR #1068 was parked as high risk only because "Authority" appeared in a changelog line; #1050, #1056, #1061, #1063 and #1066 parked the same way.
- "Identifier part" means the literal bounded by start/end of word, `_`, `-`, `.`, `/`, a digit, or a camelCase boundary; `oauth`/`OAuth` stays a match. The pinned test table is the contract, not the regex.

## Dependencies
- Depends on: none
- Blocks: none

## Risks
- Narrowing a correctness gate: a real credential change spelled in an unlisted way could stop matching. Mitigation: the MUST-match table, and every path rule is unchanged.

## Validation (must pass before merge)
1. **Static — classifier tests:** `bash loomwright/scripts/test-classify-risk.sh` passes, including the new MUST/MUST-NOT table.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
3. **Static — real false positive:** `classify-risk.sh` run against PR #1068's base/head reports no `content:` reason for `*auth*`.

## Depends on
none

## Touches
loomwright/scripts/classify-risk.sh
loomwright/scripts/test-classify-risk.sh

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-24T09:26:55Z
- **Brief:** .supervisor/jobs/done/2026-12-24-risk-classifier-whole-word-content.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1305
