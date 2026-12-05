# A long-running worker hands over to a fresh one — evidence

Item: `.supervisor/requirements/2026-12-03-104207-a-long-running-worker-hands-over-to-a-fresh-one.md`
(Validation 4). Branch: `feature/worker-hands-over-to-a-fresh-worker`. Date: 2026-12-04.

**Status: the running-system check is PENDING.** The change is prompt text (worker Step 4.5, the Execute Manager and
Supervisor handover routing, the `Handover:` spawn lines) plus validator rule 14. A Supervisor run on this branch's own
brief runs the installed (old) plugin, so a worker that hands over could not be observed inside this PR's run. This
file records the exact reproduction and the lines to capture. It carries no verdict line. Before merge, the owner runs
the item below on this branch's plugin, pastes the captured lines into the fenced block at the end, and adds the
verdict line under it only if every condition holds.

What was verified inside the run (not a substitute for the check below): `validate-worker-result.py` rule 14 accepts a
`status: partial` block with `handover` and no `self_review`, and rejects `handover` on any other status or with an
empty value (`loomwright/scripts/test-result-validators.sh` §B, with a mutation control per pinned case).

## 1. Set up

1. Install this branch's plugin (`CLAUDE.md` §"Adding or Modifying Agents" step 4) in the checkout that will run the
   item, so the worker, Execute Manager and Supervisor prompts are this branch's.
2. Pick one item whose brief has a long subtask. The 2026-12-03 baseline is ~78 calls per worker
   (`docs/evidence/worker-context-pack.md`), so a limit well under that forces a handover.
3. Merge these two keys into `.supervisor/config.json` of that checkout (keep any keys already there, such as
   `auto_review`; `/automate` restores the file byte-for-byte after its run phase, so they survive):

   ```json
   {"worker_handover_calls": 30, "worker_handover_max": 2}
   ```

   `worker_handover_calls` is the tool-call count at which a worker hands over (a positive integer; absent or invalid
   means handover is off). `worker_handover_max` is the maximum handovers per subtask (default `2`). Leave the `worker`
   write seat unrouted: a routed seat turns handover off.

## 2. Run

```bash
/automate <the item>
```

Let the item run to its normal park (`awaiting_merge` sequentially, `ready_for_release` in a lane). Note the run id
(`.supervisor/automate/<run_id>.md`).

## 3. Capture

All four must come from this one run.

1. **Worker 1 handed over.** The `worker_handover: <subtask_id> 1/2 note=<path>` line from the Supervisor state file's
   Decisions Log (`.supervisor/state.md`; written by `record_decision`), and worker 1's `WORKER_RESULT` lines
   `status: partial` and `handover: <path>` from its transcript.
2. **Worker 2 finished.** Worker 2's `WORKER_RESULT` `status: completed` line for the same subtask (no `handover`).
3. **The item parked.** The item's `parked` line in the run file's `## Progress`, or the `Decide` row of the per-item
   report below.
4. **First-call sizes.** The per-item report with model calls. It is printed by `read-token-ledger.sh --per-item`,
   which reads real usage from the Claude Code transcripts (the `emit-token-ledger.sh` proxy ledger is never mixed
   in):

   ```bash
   bash loomwright/scripts/read-token-ledger.sh --per-item .supervisor/automate/<run_id>.md --call-mix
   ```

   Capture the item row, its Build phase row (`First-call context` = `<main> / <agents>`; agents is the MEAN of each
   agent instance's first call) and the `worker` row of the Call mix table (`instances` must be at least 2). The
   report averages instances, so take each worker's own first-call context from its transcript. Run with bash, with
   `<cc session id>` = the Supervisor (or lane) Claude Code session id the report's session notes name:

   ```bash
   for m in ~/.claude/projects/*/<cc session id>/subagents/agent-*.meta.json; do
     case "$(jq -r .agentType "$m")" in *:worker) ;; *) continue ;; esac
     t="${m%.meta.json}.jsonl"
     jq -rs --arg f "$(basename "$t")" '[.[] | select(.message.usage? != null)] | sort_by(.timestamp) | .[0]
       | "\($f) first=\(.timestamp) context=\((.message.usage.input_tokens // 0)
           + (.message.usage.cache_creation_input_tokens // 0) + (.message.usage.cache_read_input_tokens // 0))"' "$t"
   done
   ```

   One line per worker instance, in spawn order by `first=`. Worker 1 is the one whose result carried `handover`.

## 4. Judge

Validation 4 holds when all of these are true in the captured lines:

- worker 1's result is `status: partial` with `handover`, and a `worker_handover:` decision line names its note;
- worker 2's result for the same subtask is `status: completed`;
- the item reached its normal park;
- worker 2's first-call context is within ~20% of worker 1's: `abs(w2 - w1) / w1 <= 0.20`.

If any is false, record the lines and the failing condition here, with no verdict line.

## 5. Captured output (PENDING — owner-run before merge)

```text
pending — paste the four captures from section 3 here
```

## 6. Sandbox attempts (2026-12-05) — no handover observed

Two runs in a sandbox repo, each a one-subtask item, `/automate` with fresh phase sessions and this PR's plugin (`--plugin-dir`):

| Run | `.supervisor/config.json` | Worker's `Handover:` line | Worker's tool calls | Result |
|---|---|---|---|---|
| 1 | `{"worker_handover_calls": 12, "worker_handover_max": 2}` | `limit=12 … 1 of 2` | 6 | `completed`, no handover |
| 2 | `{"worker_handover_calls": 3, "worker_handover_max": 1}` | `limit=3 tool calls, handover 1 of 1` | 3 | `completed`, no handover |

What this shows: Supervisor passes the configured limit to the worker. What it does not show: the handover itself. Both workers batched the whole task into a few large calls (run 2 wrote nine files in one Bash call), so neither passed its limit with work left. The limit counts tool calls, not context size, so a worker that grows its context through a few large calls never hands over.

Validation 4 is waived by the owner for this PR, to be confirmed in real runs after release. Section 5 stays pending and this file carries no verdict line.
