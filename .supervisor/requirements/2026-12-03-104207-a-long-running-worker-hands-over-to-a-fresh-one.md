# A long-running worker hands over to a fresh one

## Status: done
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1106

**As the** owner running `/automate`,
**I want** a worker whose context passes a size limit to write a short progress note and stop, so that a fresh worker continues from that note,
**so that** the expensive tail of long workers (each call re-sending ~200k) is replaced by a fresh start.

## Problem

A worker's context only grows: it starts at ~40k and the largest reach ~205k, so its late calls cost about five
times its early ones. Nothing lets a worker hand its remaining work to a fresh worker; the only continuation today
is resuming the same agent, which keeps its whole context.

## Evidence — observed 2026-12-03 (worker transcripts)

- Largest worker: 154 calls, growing from ~40k to ~205k; 38% of its growth was its own written code and edits.
- Workers: ~29M input tokens per item, the largest cost in an item.

## Acceptance criteria

**Happy path**
- [ ] Given a worker whose context passes the configured limit with work left, when it reaches a safe point (no uncommitted half-edit), then it writes a progress note (done, remaining, files touched, checks run and their state) and returns `WORKER_RESULT` with `status: partial` and the optional field `handover` set to the note's path.
- [ ] Given a `WORKER_RESULT` with `handover`, when the Execute Manager (or the Supervisor on the Single-Agent path) reads it, then it starts a fresh worker on the same subtask and worktree with the note as its starting context, and does not count it as a failure.
- [ ] Given the chain of workers on one subtask, when the subtask completes, then the final `WORKER_RESULT` covers the whole subtask as one worker's would.

**Edge cases**
- [ ] Given no limit configured, when workers run, then behaviour is unchanged.
- [ ] Given a subtask that has already handed over the maximum number of times, when the next worker passes the limit, then it continues to completion without handing over.
- [ ] Given a `handover` path that does not exist, when the manager reads the result, then it treats the result as a plain `partial` (today's path) and logs why.

**Error scenarios**
- [ ] Given `handover` present with `status` other than `partial`, when the result is validated, then the validator rejects it.

## Non-goals

- No change to how subtasks are planned or split.
- No automatic compaction of a worker's context.
- No change to `status: completed` or `failed` meanings.

## Owner decisions

- 2026-12-03 (this /product-owner session): included in this batch ("Worker handover").
- 2026-12-03 (PO-ASSUME gate, "Proceed anyway"): the result form is `status: partial` plus a new optional `handover` field holding the progress note's path; the manager starts a fresh worker from that note.

## Validation (must pass before merge)

1. **Static — result validator:** `scripts/validate-worker-result.py` accepts `handover` only with `status: partial` and a non-empty path, with tests covering accept and reject cases.
2. **Static — contract parity:** `bash scripts/check-contract-parity.sh` and `bash loomwright/scripts/test-check-contract-parity.sh` pass with the WORKER_RESULT row updated in the same change as `docs/result-schemas/worker-result.md`.
3. **Static — pre-push:** `bash scripts/ci-local.sh --affected` passes.
4. **Running system — one real handover:** on an item with a long subtask and a low limit set, one worker hands over, a fresh worker finishes, the item reaches its normal park, and the per-item report shows the second worker starting near the first one's starting size.

## Priority: Phase 2

**Rationale:** largest effect on the most expensive agent, but it changes a result contract and the manager's lifecycle, so it lands after the worker prompt work it builds on.

### Assumptions

- A worker can read its own context size (or a proxy such as its call count) at a safe point; if it cannot, the limit is a call count.
- The Execute Manager's existing handling of `partial` is the natural place for the new branch.

### Dependencies

- Depends on: worker context-pack story (both touch `agents/worker.md`); per-item report story
- Blocks: none

### Risks

- A thin progress note makes the fresh worker redo work. Mitigation: the note's required contents are listed in the AC, and the running-system check compares total worker calls.

## Depends on

2026-12-03-104206-workers-start-from-a-context-pack-and-check-once.md
2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md

## Touches

loomwright/agents/worker.md
loomwright/agents/execute-manager.md
loomwright/agents/supervisor.md
loomwright/docs/result-schemas/worker-result.md
loomwright/scripts/validate-worker-result.py
loomwright/scripts/test-check-contract-parity.sh
scripts/check-contract-parity.sh
loomwright/skills/async-orchestration/SKILL.md
loomwright/docs/prompt-token-budgets.json
loomwright/docs/ARCHITECTURE_CONTRACTS.md

<!-- loomwright:requirement-closeout -->
## Status: done
- **Completed:** 2026-12-05T05:14:33Z
- **Brief:** .supervisor/jobs/done/2026-12-04-worker-hands-over-to-a-fresh-worker.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1106
