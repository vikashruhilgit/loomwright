# Workers start from a context pack and check once — evidence

Item: `.supervisor/requirements/2026-12-03-104206-workers-start-from-a-context-pack-and-check-once.md`
(Validation 4, Part C). Branch: `feature/workers-start-from-a-context-pack`. Date: 2026-12-04.

**Status: the post-change measurement is PENDING.** The change is a digest section plus prompt text. A Supervisor run
on this branch's own brief runs the installed (old) plugin, so the post-change worker call mix cannot be taken inside
this PR's run. This file records the baseline and the exact command, and leaves the post-change row pending. It
carries no verdict line. Before merge, the owner runs one `/automate` item on this branch's plugin and fills the row
at the end of this file.

## Baseline (2026-12-03)

From the requirement's Evidence section (worker transcripts of the last ~7 `/automate` items, observed 2026-12-03):

| Measure | Baseline |
|---|---|
| Workers per item | 2.2 |
| Calls per worker | ~78 |
| Worker input on look-ups | 18% |
| Worker input on test/check runs | 22% |
| Worker input on waiting/polling | 9% |
| Test or check runs per item (workers and fixers) | ~97 |

The post-change row is judged against the first three worker figures that Part C names: calls per worker (~78),
look-up share (18%) and wait/poll share (9%).

## Command — call mix for one `/automate` item

Flags were checked against the script's usage line (`--per-item <run-file path | run_id> [--projects-dir <dir>]
[--root <checkout>]... [--call-mix]`):

```bash
bash loomwright/scripts/read-token-ledger.sh --per-item <run file> --call-mix
```

`<run file>` is the item's run file, `.supervisor/automate/<run_id>.md` in the checkout that ran it (add
`--root <checkout>` when running from elsewhere). Read the `worker` row of the **Call mix** table: `Calls per
instance` (calls per worker), the `look-up` cell (look-up share) and the `wait/poll` cell (wait/poll share). Call
kinds come from `loomwright/scripts/token-ledger-call-kinds.sh` (a heuristic by tool name and Bash command text), so a
baseline from a hand analysis and a reader figure can differ; if the owner wants a like-for-like baseline, run the same
command over one pre-change run file and record it beside the 2026-12-03 figures.

## Post-change worker row (PENDING — owner-run before merge)

| Measure | Baseline | Post-change | Below baseline? |
|---|---|---|---|
| Calls per worker (`worker` row, `Calls per instance`) | ~78 | pending — run one item on this branch's plugin | pending |
| Look-up share (`look-up` cell) | 18% | pending — run one item on this branch's plugin | pending |
| Wait/poll share (`wait/poll` cell) | 9% | pending — run one item on this branch's plugin | pending |

Part C holds when all three post-change figures are below their baseline (calls per worker < 78, look-up share < 18%,
wait/poll share < 9%) on one real item run on the changed plugin. Until the owner fills this row, Part C is unmeasured.
