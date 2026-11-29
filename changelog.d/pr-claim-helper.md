<!-- bump: minor -->
New `pr-claim.sh` claim helper for loomwright-orca CLAIM.md v1, with the `release --parked` handover to pr-merge
`loomwright/scripts/adapters/orca/pr-claim.sh` is Loomwright's one implementation of the loomwright-orca PR claim contract
(docs/CLAIM.md v1). It has the subcommands `take`, `renew`, `renew-if-due`, `assert`, `release`, `holder` and
`session-check`. It reads and writes the same comment markers as the Orca bots and the claim-guard hook. Out of
scope (an owner not in `LOOMWRIGHT_CLAIM_OWNERS`) or with no `gh`, it makes no GitHub call. A claim that is in
scope but cannot be read fails closed with exit 12. `release` always exits 0. `release --parked` is the
HANDOFF.md §5 park, in this order: it hands the claim to the merge bot with the reference `claim-step.js
handover` (no gap, never two holders), adds `loomwright:parked`, and sends the `loomwright-handoff v1` body
with `orca orchestration send --type status` (Orca refuses `--type handoff` from a dispatched worker, which is how `/automate` usually runs). The loomwright-orca checkout comes from `LOOMWRIGHT_ORCA_CHECKOUT` or from the
installed claim-guard hook entry. If Orca, the checkout, `node` or the PR head is missing, or the handover is
refused, it releases first and then adds the label. A send that fails after the handover hands the claim back.
Every external call runs under a 20-second watchdog, and every path exits 0. No caller uses the helper yet:
wiring it into the review drains and `/automate` is the next two items.
