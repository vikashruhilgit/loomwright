# Park receiver readiness — plan doc (index document, not an implementable item)

## Status: done (index document — nothing to implement)

## Why now
Issue #1065. A park hands the claim to pr-merge even when pr-merge is not accepting; loomwright-orca#26
(6090fa7) shipped `claim-step receiver`, so Loomwright can now ask first and fall back.

## Owner decisions
none recorded

## Order
| Item | Delivers | Depends on | Can run in parallel with |
|---|---|---|---|
| 023436 | park asks receiver first; non-accepting fallback tells the stand-in | none | none |

## Run
/automate --backlog .supervisor/requirements/_BACKLOG-2026-12-02-023437-park-receiver-readiness.md --auto-merge
One item.

## Considered and not queued
none

## Revisit when
loomwright-orca changes the receiver contract.

## Checklist
- [ ] .supervisor/requirements/2026-12-02-023436-park-asks-the-merge-bot-whether-it-accepts-before-handing-the-claim-over.md
