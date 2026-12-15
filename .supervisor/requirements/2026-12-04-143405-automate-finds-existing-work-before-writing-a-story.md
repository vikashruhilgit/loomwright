# /automate finds existing work before writing a story

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1195

Source: owner request, 2026-12-04, while running `/automate https://vendsy.atlassian.net/browse/ENT-10442` in `vendsy/hub` (loomwright 18.3.0).

**As an** owner who starts `/automate` with a ticket key or URL,
**I want** the engine to look for a requirement or job that already covers that ticket before it runs `/product-owner`,
**so that** a second `/automate` for the same ticket reuses, resumes or reports the existing work instead of writing a duplicate story and planning it again from scratch.

### Problem (checked against origin/main, 9da358d)

1. Prompt intake runs `/product-owner` on the prompt text directly (`skills/automate-loop/intake.md` §"Prompt source", line 7). No step looks at what already exists first.
2. Folder intake skips only files stamped `## Status: done` (intake.md line 16). Prompt intake has no such check at all.
3. Nothing matches a prompt (or a ticket key in it) against `.supervisor/requirements/*.md` or `.supervisor/jobs/{pending,in-progress,done,failed}/*.md`. The only brief reuse is RESUME continuing the same run's `jobs/in-progress/<task>.md` (`scripts/automate-next-step.sh`, the resume arms). Bare `/automate` resumes run files, never matches a prompt.
4. In branch mode, requirements live on the metadata branch, and `meta-entry` pulls them before intake. So a lookup after `meta-entry` sees the team's requirements, not only this checkout's.

Seen 2026-12-04: hub's ENT-10442 is a one-key copy change. Intake wrote a new story with `/product-owner`. A re-run of the same command would have written a second one, because nothing looked.

## Acceptance Criteria

**Lookup (a script, never a model)**
- [ ] Given a prompt-source `/automate "<text>"`, when intake starts (after `meta-entry` and `pick-guard`, before `/product-owner`), then a new read-only helper `automate-helpers.sh intake-lookup "<prompt>"` runs first and prints one line per match, then one verdict line.
- [ ] Given a prompt holding a ticket key (`[A-Z][A-Z0-9]+-[0-9]+`, also inside a URL such as `…/browse/ENT-10442`), when `intake-lookup` runs, then it matches that key, case-sensitively and as a whole token, against the file name and the first `# ` heading of `.supervisor/requirements/*.md` (PO stories and `auto-*`, never `_BACKLOG-*`) and of `.supervisor/jobs/{pending,in-progress,done,failed}/*.md`. `ENT-104` never matches `ENT-10442`. Each match line also says where the key matched: `heading` (the first `# ` heading holds the key) or `name` (the file name only). The leftmost key can be a technical token (`UTF-8`, `CVE-2024` from `CVE-2024-12345`), so a `name`-only match is never trusted on its own (owner ruling 2026-12-15).
- [ ] Given a prompt with no ticket key, when `intake-lookup` runs, then it prints `intake-lookup: no key` and intake runs `/product-owner` exactly as today. No fuzzy text match.
- [ ] Each match line names the path, the kind (`requirement` | `job`), and the state, read from the file: a requirement's `## Status:` stamp, a job's folder (`pending` / `in-progress` / `done` / `failed`).

**Routing by what was found**
- [ ] Given no match, then the verdict is `none` and intake runs `/product-owner` as today. A requirement that does not exist is created with PO (the owner's rule).
- [ ] Precedence (owner ruling 2026-12-15): `done` is checked before `reuse`. Any match that is already done (a requirement stamped `done` / `done_with_escalation`, or a brief in `jobs/done/`) gives the `done` verdict below, even beside an unstamped requirement. A match found by file name only (no `heading` match) is never reused silently: it gives the verdict `name_only <path>`, and the engine asks `AUT-EXISTING` (Reuse / Start new / Stop), naming the file and saying only its name matched.
- [ ] Given exactly one requirement that is not done (`pending`, `ready` or no stamp), whose first heading holds the key, and no done match, then the verdict is `reuse <path>` and intake queues that file as the single Queue item, without running `/product-owner`. One `## Progress` line records `intake reused <path> (ticket <KEY>)`.
- [ ] Given a job brief in `jobs/in-progress/` or `jobs/pending/` for the key, then the verdict is `in_flight <path>` and the engine does not start a new run. It asks `AUT-EXISTING` (Resume / Start new / Stop). Resume prints the command that continues that work. Start new runs `/product-owner` as today. Stop writes nothing.
- [ ] Given the key's requirement stamped `done` / `done_with_escalation`, or a brief in `jobs/done/`, then the verdict is `done <path>` and the engine asks `AUT-EXISTING` (Start new / Stop), saying the ticket looks finished and naming the file.
- [ ] Given more than one live match (for example two requirements not done), then the verdict is `ambiguous` and every match is listed. The owner picks one, or Start new / Stop. Nothing is reused silently.
- [ ] Given a `jobs/failed/` brief only, then the verdict is `none` with the failed brief named as context, and intake runs `/product-owner`.

**Fail closed and non-interactive**
- [ ] Given an unreadable requirements or jobs directory, when `intake-lookup` runs, then the verdict is `unreadable — <why>` and intake asks before writing a story. It never reads that as `none`.
- [ ] Given `--non-interactive-fallback`, when the verdict is `in_flight`, `done`, `name_only`, `ambiguous` or `unreadable`, then nothing is asked, no run file is created, and the engine prints `automate: existing_work_non_interactive <verdict> <paths>` and stops. `reuse` and `none` proceed without asking.

**Catalog and mirrors**
- [ ] Given the new `AUT-EXISTING` question, when the PR lands, then `docs/LANE_GATES.md` (catalog row), `docs/ARCHITECTURE_CONTRACTS.md` §"Question-gate inventory" (can't-ask row), `scripts/lane-policy.sh catalog`, `skills/automate-loop/intake.md` and `commands/automate.md` name it in the same change. The `automate-helpers.sh --help` golden is updated for `intake-lookup`.

## Non-goals
- Folder and backlog sources. They already enqueue named files, and the done-skip covers them.
- Fuzzy or semantic matching of prompts without a ticket key.
- Reading the issue tracker (Jira, GitHub). The lookup reads local and metadata-branch files only.
- Routing by task size. That is the companion item `2026-12-04-143406-automate-routes-each-item-by-tier.md`.

## Owner decisions
- 2026-12-04 (owner, hub session): "check down any requirement or pending job … if requirement not available then create it with PO". The lookup runs first. PO runs only when nothing usable is found.
- 2026-12-04 (owner): asked for these to be written as requirements in the LW repo and run with `/automate`.

## Priority: MVP
**Rationale:** Duplicate stories and duplicate planning cost a full Launch Pad run (about 15 minutes and three plan-review rounds on ENT-10442). The fix is one read-only lookup before an existing step.

## Assumptions
- Defect evidence: observed — on 2026-12-04 in hub, `/automate <ENT-10442 URL>` went straight to `/product-owner` (run `automate-2026-12-04-132038`, `## Progress` line `run created from prompt … via /product-owner`). On origin/main 9da358d, `intake.md` §"Prompt source" and `automate-helpers.d/intake.sh` contain no lookup.
- The helper belongs in `automate-helpers.d/intake.sh`, beside the other intake resolvers. The planner may choose another module if the help golden and dispatch tests follow.
- A ticket key in the file name or first heading is how PO-written stories already carry it. Hub's `…-ent-10442-…md` is lower-case in the file name, so the file-name match must be case-insensitive while the heading match stays exact. The planner fixes the rule and pins it with tests.

## Dependencies
- Depends on: none.
- Blocks: `2026-12-04-143406-automate-routes-each-item-by-tier.md`. Both edit `commands/automate.md` and `skills/automate-loop/intake.md`.

## Risks
- **False reuse.** A key inside unrelated text (for example "relates to ENT-9388") could match the wrong story. Mitigation: match only the file name and first heading, never body text.
- **Mirror drift.** The new gate is restated in five surfaces. House rule: a restating copy changes in the same PR as its authority.
- **Prompt growth.** `intake.md` and `commands/automate.md` have token budgets (`docs/prompt-token-budgets.json`). `check-token-budget.sh` fails CI if they are exceeded.

## Validation (must pass before merge)
1. **Static — helper cases:** `scripts/test-automate-helpers.d/` gains `intake-lookup` cases on a fixture tree: no key gives `no key`; a key in a URL; a whole-token match (`ENT-104` vs `ENT-10442`); each verdict (`none`, `reuse`, `in_flight`, `done`, `ambiguous`, `unreadable`); `_BACKLOG-*` is never matched; `jobs/failed` alone gives `none`.
2. **Static — repo gates:** `bash scripts/ci-local.sh --affected` passes, including `check-token-budget.sh`, `check-doc-currency.sh` and the help golden; `bash scripts/check-version-bump.sh` passes with a `changelog.d/` fragment; `scripts/test-lane-policy.sh` asserts `AUT-EXISTING` is human-only.
3. **Running system — a repeated ticket is found:** in a sandbox repo, run `/automate "PROJ-1 add a footer link"`, then run the same command again. The second run prints the `reuse` (or `in_flight`) verdict and does not run `/product-owner`. Record the output in `docs/evidence/automate-intake-lookup.md` with its verdict line.

## Depends on
none

## Touches
loomwright/scripts/automate-helpers.d/intake.sh
loomwright/scripts/automate-helpers.sh
loomwright/scripts/fixtures/automate-helpers-help/intake.golden
loomwright/scripts/test-automate-helpers.d/21-intake-lookup.sh
loomwright/scripts/lane-policy.sh
loomwright/scripts/test-lane-policy.sh
loomwright/skills/automate-loop/intake.md
loomwright/commands/automate.md
loomwright/docs/LANE_GATES.md
loomwright/docs/ARCHITECTURE_CONTRACTS.md
changelog.d/automate-intake-lookup.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-15T13:33:12Z
- **Brief:** .supervisor/jobs/done/2026-12-14-automate-finds-existing-work.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1195
