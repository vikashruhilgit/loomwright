<!-- bump: minor -->
Host limits in `commands[]`, from one entry-point pin rule
`capabilities.json` now tells a host which commands, flags and subcommands it may never offer as a button. Each
`commands[]` entry carries `host_limit` (`never_from_host`, `manual_only` or `null`) and `host_limits` (`{token: limit}`
for each declared flag or subcommand the rule pins on its own). `/automate` reads `never_from_host`, with `--auto-merge`
and `--merge-parked` in `host_limits`, and `/janitor` reads `manual_only`, as does `janitor-report.sh act` (only its
`--json` / `--root` report is exempt). Both fields come from ONE rule in
`build-capabilities.sh`: the `HOST_LIMIT_RULE` table and its one jq evaluator, `host_limit_of`. The rule pins entry
points (whole commands, whole scripts, one subcommand word, one flag), with read-only allowlists of a script's first
argument as the only exemptions, and never lists dangerous tokens. So `/automate --resume` and `run-lock.sh release`
without `--force-unlock` are limited too, matching is case-insensitive, and a script matches by basename whatever
path precedes it. Shell operators and redirects stay words of their own, so `run-lock.sh >status release` is
limited too; shell expansion (globs, brace lists, variables) is not resolved, so a host passes literal tokens. Two new read-only probes, `--host-limit <token>…` and `--host-limit-rule`, evaluate or print the
rule without generating. `test-build-capabilities.sh` shows each pin is load-bearing (deleting it from a scratch
generator lets the invocation through). It also checks the rule's form against the real tree: every pinned command,
script, `case` label and declared flag exists, and each fail-closed form rule of the table parser has a mutant. The
contract's honest limit names the routes the rule cannot see: a script, skill or sourced function that reaches a
pinned entry point under another name. `CAPABILITIES_CONTRACT.md` documents both fields and the pinned entry
points. `contract_schema_version` stays 1 (additive).
