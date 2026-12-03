# The per-item report shows model calls and what they did

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1076

**As the** owner running `/automate`,
**I want** the per-item cost report to show how many model calls each phase and agent made, how big each call was, and what kind of work those calls did,
**so that** I can see where an item's calls go and check that a call-reduction change actually cut them.

## Problem

`read-token-ledger.sh --per-item` already reports real token usage per item, phase and agent type. It does not show
the number of calls per agent type, the average context per call, the starting context, or what the calls were
spent on (looking things up, reading, running checks, waiting, editing). A hand analysis on 2026-12-02/03 had to
re-read the transcripts with ad-hoc scripts to get those numbers. Every other story in this set names a
before/after figure, and today nothing in the plugin can produce it.

## Evidence — observed 2026-12-03 (ad-hoc analysis of the last ~7 `/automate` items, transcripts under the Claude Code projects directory)

- ~524 model calls per item at ~150k average context; 85% of calls used one tool.
- By call type (share of input): look-ups ~25%, test/check runs 17%, reads 6%, waiting/polling 6%.
- Workers: 2.2 per item, ~78 calls each, starting at ~40k and peaking at ~205k.

## Acceptance criteria

**Happy path**
- [ ] Given a run file whose items have transcripts, when `read-token-ledger.sh --per-item <run file>` runs, then each item and phase row also shows the number of model calls, the average context per call and the first-call (starting) context, main thread and agents.
- [ ] Given the same run, when the report runs with a call-mix option, then each item gets one row per agent type with its call count and the share of its input spent on each call kind: look-up, read, run tests/checks, edit/write, git/gh, wait/poll, spawn/message agent, no tool.
- [ ] Given the same run, when the call-mix option runs, then it also prints the share of calls that used exactly one tool and the input spent on a single look-up that directly followed another single look-up.
- [ ] Given a message written several times in a transcript, when calls are counted, then it counts once per `message.id`, the rule the report already applies to tokens.

**Edge cases**
- [ ] Given an item with no readable transcript, when the report runs, then its call figures read `—` and the report still exits 0.
- [ ] Given a Bash command that matches no call kind, when it is classified, then it is counted as `other`, never dropped.

**Error scenarios**
- [ ] Given an unreadable run file, when the report runs, then it behaves as `--per-item` does today (fail-safe, exit 0, a reason on stderr).

## Non-goals

- No dollar figures (the report's existing rule).
- No change to the token-ledger proxy events or `--session` / `--run-id` output.
- No dashboard; `/insights` integration is out of scope.

## Owner decisions

- 2026-12-03 (this /product-owner session): measuring an item's calls and context is included in every batch of call-reduction work, because the other stories are checked with it.

## Validation (must pass before merge)

1. **Static — the report's own suite:** `bash loomwright/scripts/test-read-token-ledger.sh` passes, with new cases over `token-ledger-fixtures/per-item/` that pin the call count, average and first-call context, and the call-mix rows.
2. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
3. **Running system — a real run:** `read-token-ledger.sh --per-item .supervisor/automate/automate-2026-11-21-045321.md` prints call counts and call-mix rows for both items, within a few percent of the hand analysis (worker ~78 calls per agent, ~85% single-tool calls).

## Priority: MVP

**Rationale:** every other story in this set names a before/after figure that only this report can produce.

### Assumptions

- The transcripts' tool-use blocks carry the Bash command and Read arguments needed to classify a call (true in every transcript read on 2026-12-03).
- Call kinds are a fixed, documented list in the script header; the classifier is a heuristic and says so.

### Dependencies

- Depends on: none
- Blocks: every other story in this set (their Validation uses this report)

### Risks

- Classification by command text mislabels some calls (for example a grep of a driver script). Mitigation: document the heuristic, keep `other` visible.
- Claude Code's transcript format can change; the reader already depends on it and fails safe.

## Depends on

none

## Touches

loomwright/scripts/read-token-ledger.sh
loomwright/scripts/test-read-token-ledger.sh
loomwright/scripts/token-ledger-fixtures/per-item

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-03T11:56:54Z
- **Brief:** .supervisor/jobs/done/2026-12-03-per-item-report-model-calls.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1076
