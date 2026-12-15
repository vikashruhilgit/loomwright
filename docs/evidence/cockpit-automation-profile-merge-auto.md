# Evidence — who may set `merge: auto` from a host: the cockpit action `automation-profile.set`

**Item:** `2026-12-05-093306-capabilities-declare-host-callable-reports-and-actions` (the cockpit declares
`automation-profile.sh get` / `set` as a host-callable report and action). **Decision recorded here:** the
action is declared `manual_only: true`. No new registry rule, field or validation was added for it.

## The question

`loomwright/docs/cockpit.json` now declares the action `automation-profile.set`, which runs
`scripts/automation-profile.sh set --key <key> --value <value> --by studio` in the checkout. Through it a host
(Loomwright Studio's owner-only route) can write every profile key, including `merge: auto` and
`trust_unprotected: true`. Those two values reach what the `--auto-merge` flag reaches: `merge: auto` raises
`/automate`'s mode to auto-merge for an item whose mode came from the default, and `trust_unprotected: true`
widens the merge gate's condition 4 (`skills/automate-loop/SKILL.md` §10). HOST LIMITS pins `--auto-merge`
`never_from_host`. So the registry has to say how a host may offer this write.

## What the existing rules say

Probed with the generator's own read-only probe (`build-capabilities.sh --host-limit`, the one evaluator
`host_limit_of`), on this branch:

```
$ bash loomwright/scripts/build-capabilities.sh --host-limit scripts/automation-profile.sh set --key '<key>' --value '<value>' --by studio
null
$ bash loomwright/scripts/build-capabilities.sh --host-limit scripts/automation-profile.sh get --json
null
$ bash loomwright/scripts/build-capabilities.sh --host-limit /automate --auto-merge
never_from_host
```

- **`host_limit_of`** returns `null` for the action's invocation: no HOST LIMITS line pins
  `automation-profile.sh`, and no token of the invocation is pinned on its own. The report's invocation is
  `null` too, as a report's must be.
- **`effect`** is `local-write`: the action writes the user-scope profile store and its log, nothing outside the
  machine. Its command, `setup`, declares `effect: outward`, so the action is not above its command. The
  registry's rule forces `manual_only` only for `effect: outward`, `never_from_host: true` or `refuses: null`;
  none applies.
- **Declared:** `manual_only: true`, `never_from_host: false`. The rule lets an action be stricter than
  `host_limit_of` and never weaker (`docs/CAPABILITIES_CONTRACT.md` §"Cockpit", *Actions*), so this needs no new
  rule. `build-capabilities.sh --check` and `test-build-capabilities.sh` pass with it.

## Outcome

A host may change `merge` to `auto` (or `trust_unprotected` to `true`) only as an owner-clicked manual action,
never as a one-click signal fix or an automatic step: a signal can never resolve to a `manual_only` action
(the registry refuses it), and the host shows the action only for the owner to run by hand. Every write the
action makes is logged `… by studio` in the profile log, so a host-made change is told apart from a `/setup`
(`by setup`) or a hand-run (`by owner`) one.

## Rejected alternative: `manual_only: false`

The existing rules would also accept `manual_only: false` (the limit is `null` and the effect is
`local-write`). It is rejected because it would let a host offer "set merge to auto" as an ordinary action it
may run without the owner's click, a second way to the auto-merge reach that HOST LIMITS keeps from hosts for
the `--auto-merge` flag. The other options were rejected for scope: a HOST LIMITS line for the script would
also limit the read-only `get` paths (and the reports may carry no limit), and a per-value rule (limit only
`merge=auto`) would be a new registry rule and field, which this item keeps out (the registry shape, its
validation and its contract text stay unchanged).

## Pinned by

`loomwright/scripts/test-automation-profile-host.sh` (`c_registry`): the action carries `--by studio` and
`manual_only: true`, `host_limit_of` is `null` for its invocation, and `capabilities.json` publishes it. Its
mutation controls flip `studio` to `owner` and `manual_only` to `false` on a scratch copy of the registry and
check that `c_registry` turns red.
