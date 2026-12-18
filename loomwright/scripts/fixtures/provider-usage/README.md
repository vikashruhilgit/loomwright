# Provider usage fixtures

`grok-envelope-2026-12-18.json` is Grok Build CLI's `--output-format json` answer to one paid probe
(`docs/evidence/provider-usage-probe.sh --provider grok --spend`, 2026-12-18T04:13:48Z, grok-4.7-build), rebuilt from
the probe's scrubbed output (`docs/evidence/provider-usage-probe.md`). Every number under `usage`, `total_cost_usd*`
and `modelUsage` is as measured. Every string is a placeholder of no meaning: the reply text, the stop reason, the ids
and the cwd. `num_turns` was printed as a number without its value, so it is `1` here. It pins the
`envelope_v1` usage shape that `adapters/providers/usage-lib.sh` parses.
