# All open items, one parallel run — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
On 2026-12-05 the board (`automate-helpers.sh backlog`) showed 43 open items across eight plan docs and one folder, none in flight. This doc lists every open item once, in priority order, so ONE `/automate --parallel` run can work through them; the wave planner fills each round from this order. The group plan docs stay the record of each group's own decisions and order.

## Checklist
- [ ] .supervisor/requirements/2026-12-05-093301-ready-means-every-check-at-the-head-is-green.md
- [ ] .supervisor/requirements/2026-12-05-093302-auto-merge-gate-uses-the-configured-base-branch.md
- [ ] .supervisor/requirements/2026-12-05-093303-one-close-out-leftover-handler-for-every-path.md
- [ ] .supervisor/requirements/2026-12-05-093304-per-repo-automation-profile-set-via-setup.md
- [ ] .supervisor/requirements/2026-12-03-190508-one-machine-readable-setup-status.md
- [ ] .supervisor/requirements/2026-12-03-190509-command-detail-in-commands.md
- [ ] .supervisor/requirements/2026-12-03-190512-host-limits-from-one-entry-point-pin-rule.md
- [ ] .supervisor/requirements/2026-12-03-190510-host-surfaces-registry-reports-actions-signals.md
- [ ] .supervisor/requirements/2026-12-03-190511-setup-status-report-and-base-branch-signal.md
- [ ] .supervisor/requirements/2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions.md
- [ ] .supervisor/requirements/2026-11-21-045234-held-lane-checks-requirement-drift-before-it-builds.md
- [ ] .supervisor/requirements/2026-11-21-052813-killed-supervisor-phase-resumes-instead-of-replanning.md
- [ ] .supervisor/requirements/2026-11-21-052813-lane-with-hand-merged-pr-closes-out.md
- [ ] .supervisor/requirements/2026-12-04-143405-automate-finds-existing-work-before-writing-a-story.md
- [ ] .supervisor/requirements/2026-12-04-143406-automate-routes-each-item-by-tier.md
- [ ] .supervisor/requirements/2026-11-02-170050-reviewer-checks-what-a-changed-contract-breaks.md
- [ ] .supervisor/requirements/2026-11-13-220040-plain-language-rule-and-glossary.md
- [ ] .supervisor/requirements/2026-11-13-220041-start-of-session-messages-in-plain-words.md
- [ ] .supervisor/requirements/2026-11-13-220042-park-notices-say-why-in-plain-words.md
- [ ] .supervisor/requirements/2026-11-13-220043-ci-check-blocks-unexplained-jargon.md
- [ ] .supervisor/requirements/2026-11-13-220045-remaining-commands-use-plain-language.md
- [ ] .supervisor/requirements/2026-11-23-100810-selvedge-reads-the-response-an-action-caused.md
- [ ] .supervisor/requirements/2026-11-23-100810-selvedge-read-only-mode-and-ready-check.md
- [ ] .supervisor/requirements/2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find.md
- [ ] .supervisor/requirements/2026-11-28-081548-selvedge-run-reads-selvedge-json-from-the-base-the-plan-was-frozen-against.md
- [ ] .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-pr-claim-is-loomwrights-own.md
- [ ] .supervisor/requirements/generic-claim-budget/2026-12-04-082908-the-usage-budget-answers-from-an-owner-set-command.md
- [ ] .supervisor/requirements/usage-budget/2026-11-30-214716-budget-b-record-launch-pad-review-pr.md
- [ ] .supervisor/requirements/archive-approved/01-drain-refuses-to-heal-a-pr-that-changes-instruction-files.md
- [ ] .supervisor/requirements/archive-approved/02-telemetry-privacy-list-catches-every-github-token-prefix.md
- [ ] .supervisor/requirements/archive-approved/03-skills-spec-lint-covers-description-name-keys-and-size.md
- [ ] .supervisor/requirements/archive-approved/04-gate-condition-4-reads-rulesets-and-flags-bypass-actors.md
- [ ] .supervisor/requirements/archive-approved/05-gate-verdict-mode-judges-any-pr-head-without-merging.md
- [ ] .supervisor/requirements/archive-approved/06-gate-auto-never-auto-answers-merge-push-or-review-gates.md
- [ ] .supervisor/requirements/archive-approved/07-unattended-runs-refuse-to-continue-with-the-test-integrity-guard-unarmed.md
- [ ] .supervisor/requirements/archive-approved/08a-config-check-core-cli-floor-hooks-loaded.md
- [ ] .supervisor/requirements/archive-approved/08b-config-check-plugins-marketplaces-mcp-hooks.md
- [ ] .supervisor/requirements/archive-approved/08c-config-check-instruction-files.md
- [ ] .supervisor/requirements/archive-approved/09-headless-runs-end-with-a-named-outcome-at-every-question.md
- [ ] .supervisor/requirements/archive-approved/10-pr-scorecard-builder-single-comment-upsert-with-header-line.md
- [ ] .supervisor/requirements/archive-approved/11-armed-runs-deny-writes-that-resolve-outside-the-repositorys-worktrees.md
- [ ] .supervisor/requirements/archive-approved/12-merge-verdict-replay-mode-judges-a-merged-pr-head.md
- [ ] .supervisor/requirements/archive-approved/13-replay-eval-scores-merge-verdicts-against-a-sharper-post-merge-label.md

## Order (priority, first to last)
| Group | Items | Group plan doc |
|---|---|---|
| Trusted merge | 093301–093304 | `_BACKLOG-2026-12-05-093305-trusted-merge-and-hands-off-closeout.md` |
| Studio host contract (+ 093306 last) | 190508, 190509, 190512, 190510, 190511, 093306 | `_BACKLOG-2026-12-03-190513-host-contract-action-area.md` |
| Lane resume and close-out (#964) | 045234, 052813 ×2 | `_BACKLOG-2026-11-21-053300-lane-resume-and-closeout-gaps.md` |
| `/automate` routing | 143405, 143406 | `_BACKLOG-2026-12-04-143407-automate-right-sized-routing.md` |
| Reviewer checks contract changes | 170050 | — |
| Plain language | 220040–220045 | `_BACKLOG-2026-11-13-220050-plain-language.md` |
| Selvedge | 100810 ×3, 081548 | `_BACKLOG-2026-11-23-100810-selvedge-app-aware-checks.md` |
| Claim and usage budget | 082908 ×2, budget-b | `generic-claim-budget/…`, `usage-budget/…` |
| Archive-approved | 01–13 | folder `archive-approved/` |

Dependencies between items are read from each item's own `## Depends on`; this order only decides which ready item goes first.

## Run
/loomwright:automate --backlog .supervisor/requirements/_BACKLOG-2026-12-05-153000-all-open-items.md --parallel 3 --limit 42

- Safe mode: lanes never merge; you merge one wave PR per round.
- Each round ends at a park; `/loomwright:automate --resume` (a fresh session) starts the next round.
- Wave planner at 3 lanes on 2026-12-06 (42 open; budget-b merged in its own run): 20 rounds, snapshot below. A round is the set of items that run at the same time, one lane each; the run does NOT store this table — it re-plans from the unchecked Queue rows at the start of every round, so the real rounds can move.

## Rounds (snapshot 2026-12-06, `plan-waves --max 3`, after the Touches fixes)
Ids are the item's time stamp, or `archive-approved NN`. Round 1 starts with the command above; each later round starts with `/loomwright:automate --resume` in a new session, after you merge the previous round's wave PR.

| Round | Items |
|---|---|
| 1 | 093301 ready-means-every-…, 190509 command-detail-in-…, 100810 selvedge-reads-the… |
| 2 | 093302 auto-merge-gate-us…, 190508 one-machine-readab…, 045234 held-lane-checks-r… |
| 3 | 093303 one-close-out-left…, 190512 host-limits-from-o…, 220040 plain-language-rul… |
| 4 | 093304 per-repo-automatio…, 190510 host-surfaces-regi…, 220041 start-of-session-m… |
| 5 | 190511 setup-status-repor…, 052813 killed-supervisor-…, 052813 lane-with-hand-mer… |
| 6 | 093306 capabilities-decla…, 143405 automate-finds-exi…, 220043 ci-check-blocks-un… |
| 7 | 143406 automate-routes-ea…, 100810 selvedge-read-only…, archive-approved 10 |
| 8 | 170050 reviewer-checks-wh…, 100810 selvedge-setup-sco… |
| 9 | 220042 park-notices-say-w…, 081548 selvedge-run-reads…, archive-approved 11 |
| 10 | 220045 remaining-commands…, archive-approved 04 |
| 11 | 082908 the-pr-claim-is-lo…, archive-approved 05 |
| 12 | 082908 the-usage-budget-a…, archive-approved 12 |
| 13 | archive-approved 01, archive-approved 13 |
| 14 | archive-approved 02 |
| 15 | archive-approved 03 |
| 16 | archive-approved 06 |
| 17 | archive-approved 07 |
| 18 | archive-approved 08a |
| 19 | archive-approved 08b, archive-approved 09 |
| 20 | archive-approved 08c |

- Size check 2026-12-06: only `190509` reads large (31 files); it edits every command doc's frontmatter on purpose and states why it stays one PR.

## Not queued
- Parked: `final-state/06-corpus-entry3-discriminating-power` (paid eval, operator-run), `provider-routing/06`–`08` (no Copilot / Codex / Antigravity access).
- `proposed/` drafts (follow-ups and proposals): promote one first if you want it run.

## Revisit when
An item is added or closed outside this run, or a round parks for a reason that blocks every later round.
