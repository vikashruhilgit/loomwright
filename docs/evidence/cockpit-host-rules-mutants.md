# Cockpit host-surface rules: each adversarial mutant before and after

`loomwright/scripts/test-build-capabilities.sh` pool group `ck-c` (`--group 4`) holds one mutant per adversarial case of the host-surface rules (`loomwright/docs/CAPABILITIES_CONTRACT.md` §"Cockpit"). This file records each mutant run twice on the same fixture tree (the `(CK)` fixture copy of this branch's plugin tree, with `janitor-actionable` already removed): once under the generator at base `529373f7` (`git show "529373f7:loomwright/scripts/build-capabilities.sh"`, run with `--root <fixture>`) and once under the changed generator. `rc` is the generator's exit code; the line is its first stderr line with the `build-capabilities: docs/cockpit.json: ` prefix dropped. Recorded 2026-12-13 on macOS (case-insensitive APFS).

Row kinds:

- **new rule:** a rule this change adds. At base the mutant is accepted (rc 0), or refused only by a different, pre-existing reason; after, it is refused by its own new reason.
- **pin only:** a rule already shipped at base. The mutant is refused by the same reason at base and after; the row pins it with a test.
- **control:** a positive control, accepted at base and after.

The case-variant row is accepted at base because the base existence test (`[ -f "$ROOT/$s" ]`) is true for `scripts/Run-Lock.sh` on a case-insensitive filesystem; on Linux base refuses it as `script does not exist`. The changed generator refuses it by the path shape first, and the exact-case existence set refuses a lower-case path whose file is mixed-case (`scripts/zz-case.sh` row) on both.

| Mutant | Kind | Base rc | Base first line | After rc | After first line |
|---|---|---|---|---|---|
| positive control: read-only run-lock.sh status action accepted | control | 0 | `(none)` | 0 | `(none)` |
| an unknown key on a check | new rule | 0 | `(none)` | 1 | `reports[0]: check: unknown key extra` |
| an unknown key on a report | pin only | 1 | `reports[0]: unknown key typo` | 1 | `reports[0]: unknown key typo` |
| an unknown key on an action | pin only | 1 | `actions[0]: unknown key typo` | 1 | `actions[0]: unknown key typo` |
| an unknown key on a signal | pin only | 1 | `signals[0]: unknown key typo` | 1 | `signals[0]: unknown key typo` |
| an unknown key on a resolve | pin only | 1 | `signals[0]: resolve: unknown key typo` | 1 | `signals[0]: resolve: unknown key typo` |
| a manual_only key on a report | pin only | 1 | `reports[0]: unknown key manual_only` | 1 | `reports[0]: unknown key manual_only` |
| a manual_only key on a signal | pin only | 1 | `signals[0]: unknown key manual_only` | 1 | `signals[0]: unknown key manual_only` |
| a report declared with no <ids> in args | new rule | 0 | `(none)` | 1 | `actions[0]: a report is declared but args has no <ids>` |
| a token holding a space | new rule | 0 | `(none)` | 1 | `reports[0]: args: token is not a plain word or placeholder: "--json x"` |
| a token holding a comma | new rule | 0 | `(none)` | 1 | `actions[1]: args: token is not a plain word or placeholder: "owner,x"` |
| a token holding = | new rule | 0 | `(none)` | 1 | `signals[2]: resolve.args: token is not a plain word or placeholder: "state=x"` |
| a token ending in a newline | new rule | 0 | `(none)` | 1 | `reports[1]: args: token is not a plain word or placeholder: "--json\n"` |
| a token holding a quote | new rule | 0 | `(none)` | 1 | `actions[1]: args: token is not a plain word or placeholder: "own\"er"` |
| a token holding a slash | new rule | 0 | `(none)` | 1 | `reports[0]: args: token is not a plain word or placeholder: "a/b"` |
| a needs_input name that is not a word | new rule | 0 | `(none)` | 1 | `actions[1]: needs_input: token is not a plain word or placeholder: "re ason"` |
| a placeholder as args[0] | new rule | 0 | `(none)` | 1 | `actions[3]: args[0] must be a literal subcommand word` |
| an option as args[0] | new rule | 0 | `(none)` | 1 | `actions[0]: args[0] must be a literal subcommand word` |
| an action with no args (no subcommand) | new rule | 0 | `(none)` | 1 | `actions[3]: args[0] must be a literal subcommand word` |
| args[0] that is not a case label of the script | new rule | 0 | `(none)` | 1 | `actions[0]: args[0] is not a case label of the script: acct` |
| a free-text placeholder outside a value slot | new rule | 0 | `(none)` | 1 | `actions[1]: free-text placeholder must follow a value-taking flag: <reason>` |
| a free-text placeholder after a flag the script never names | new rule | 0 | `(none)` | 1 | `actions[1]: flag before a placeholder does not appear in the script: --zz-undeclared` |
| a flag that is only a prefix of a flag the script names | new rule | 0 | `(none)` | 1 | `actions[1]: flag before a placeholder does not appear in the script: --own` |
| a script with a .. segment | pin only | 1 | `actions[0]: script must be plugin-relative (no leading /, no .. segment, no control character)` | 1 | `actions[0]: script must be plugin-relative (no leading /, no .. segment, no control character)` |
| a case-variant script path | new rule | 0 | `(none)` | 1 | `actions[3]: script must be scripts/ plus lowercase plain segments: scripts/Run-Lock.sh` |
| an upper-case script segment | new rule | 0 | `(none)` | 1 | `reports[0]: script must be scripts/ plus lowercase plain segments: scripts/AUTOMATE-helpers.sh` |
| a dotted script segment | new rule | 1 | `reports[0]: script does not exist: scripts/automate.helpers.sh` | 1 | `reports[0]: script must be scripts/ plus lowercase plain segments: scripts/automate.helpers.sh` |
| a script whose file differs only in case does not exist | new rule | 0 | `(none)` | 1 | `reports[0]: script does not exist: scripts/zz-case.sh` |
| run-lock.sh release --owner <owner> offered as manual_only false | new rule | 0 | `(none)` | 1 | `actions[3]: action is weaker than the host-limit rule (manual_only)` |
| never_from_host without manual_only | new rule | 0 | `(none)` | 1 | `actions[3]: never_from_host requires manual_only` |
| effect outward without manual_only | new rule | 0 | `(none)` | 1 | `actions[3]: effect outward requires manual_only` |
| refuses null without manual_only | new rule | 0 | `(none)` | 1 | `actions[3]: refuses null requires manual_only` |
| a report running run-lock.sh release | new rule | 0 | `(none)` | 1 | `reports[0]: report invocation carries a host limit (manual_only)` |
| a report running automate-helpers.sh gate-eval | new rule | 0 | `(none)` | 1 | `reports[0]: report invocation carries a host limit (never_from_host)` |
| a report passing --confirm | new rule | 0 | `(none)` | 1 | `reports[1]: report passes --confirm` |
| a report passing --confirm=<value> | new rule | 0 | `(none)` | 1 | `reports[1]: report passes --confirm` |
| a signal resolving to a script | pin only | 1 | `signals[0]: resolve must name exactly one of action or command` | 1 | `signals[0]: resolve must name exactly one of action or command` |
| a signal resolving to /automate | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to an exclusive command` |
| a signal resolving to /automate --resume | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to an exclusive command` |
| a signal resolving to /janitor | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to a host-limited command` |
| a signal resolving to a never_from_host action (merge-pr) | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to a manual_only or never_from_host action` |
| a signal resolving to a manual_only action (run-lock-force-unlock) | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to a manual_only or never_from_host action` |
| positive control: a signal resolving to a plain action (lock-status) accepted | control | 0 | `(none)` | 0 | `(none)` |
| a signal resolving to /automate with exclusive off (still host-limited) | new rule | 0 | `(none)` | 1 | `signals[0]: signal resolves to a host-limited command` |
| a signal passing a host-limited flag (/backlog --auto-merge) | new rule | 0 | `(none)` | 1 | `signals[0]: signal passes a host-limited flag` |
