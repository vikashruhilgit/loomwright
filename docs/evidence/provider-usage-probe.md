# Evidence — does a provider CLI report token usage? (`provider-usage-probe.sh`)

**Status: run once, 2026-12-18T04:13:48Z, with the owner's agreement after `grok login`.** Grok's JSON answer
carries its own usage report. The shape is now code: `scripts/adapters/providers/usage-lib.sh` (`envelope_v1`),
declared by `provider-grok.sh`, recorded as `usage` by `lens-run.sh` and `write-run.sh`, pinned by
`scripts/fixtures/provider-usage/grok-envelope-2026-12-18.json`.

## Why

Before this probe, `lens-run.sh` and `write-run.sh` recorded a routed step's `cost` as `"unknown"`, and
`lens-run.sh`'s header said no provider CLI reports usage. But Grok is already called with `--output-format json` (`provider-grok.sh`'s
`provider_build_argv`), and its `--help` also lists `stream-json`. If that JSON answer carries token counts, a
routed step's tokens can be recorded instead of `"unknown"`. A shape seen once in a real answer may become code; a
shape guessed from help text may not.

## What the probe does

`docs/evidence/provider-usage-probe.sh --provider grok[:<model>] --spend` makes **one** model call, exactly the one
a routed read seat makes:

- argv from the provider file's own `provider_build_argv`: `--no-auto-update --output-format json -p <prompt>`;
- launched by the one shared launcher, `launch-provider-cli.sh`, in `isolated` mode: env scrubbed, a throwaway HOME
  holding only the declared login file (`.grok/auth.json`) or env var (`XAI_API_KEY`), its own process group, a
  hard timeout, an empty throwaway cwd;
- a fixed prompt with no repo content: `Reply with exactly the word ok.`

It prints the answer's **shape** only: every leaf path with its type. A number is printed only under a key that
names usage (token, usage, cache, cost, input, output, prompt, completion, reasoning, total), and a string is
printed only as its length, so no session id, request id, account or reply text appears. Stderr is reduced to
"matches the not-logged-in pattern: yes/no". The raw answer lives only in a `mktemp -d` dir that is removed on
exit. Without `--spend` it makes no call and prints what it would run.

Checked without spending (2026-12-18):

- the dry run prints the argv, the login names and the timeout, and stops;
- the `--spend` path, run against a stub `grok` first on PATH, went through the shared launcher and printed only
  the shape (stub's `session_id` as `<string len 3>`, `usage.input_tokens: 9`), and its scratch dir was gone
  afterwards.

## To run (after `grok login`)

```bash
bash docs/evidence/provider-usage-probe.sh --provider grok
bash docs/evidence/provider-usage-probe.sh --provider grok --spend
```

Paste the second command's output below, unedited except for the repo path.

## Result

One call, run by the owner's session from the checkout at `2f34d353`. The output is unedited: the probe prints
only the shape, numbers under usage keys, and strings as their lengths.

```text
provider-usage-probe — provider grok (cli grok)
  date: 2026-12-18T04:13:48Z
  cli on PATH: yes
  argv (after the binary): --no-auto-update --output-format json -p Reply\ with\ exactly\ the\ word\ ok. 
  launch: launch-provider-cli.sh isolated, empty throwaway cwd, timeout 120s
  login files that may cross (names only): .grok/auth.json
  login env vars that may cross (names only): XAI_API_KEY
  exit: 0 · timed out: 0 · stdout bytes: 772 · stderr bytes: 0
  output matches the not-logged-in pattern: no
  stdout is one JSON object: yes
  shape (every leaf; numbers only under a usage key; strings as their length):
    text: <string len 2>
    stopReason: <string len 8>
    sessionId: <string len 36>
    requestId: <string len 36>
    cwd: <string len 89>
    usage.input_tokens: 4382
    usage.cache_read_input_tokens: 10112
    usage.cache_creation_input_tokens: 0
    usage.output_tokens: 29
    usage.reasoning_tokens: 28
    usage.total_tokens: 14523
    num_turns: <number>
    total_cost_usd: 0.013994
    total_cost_usd_ticks: 139940000
    modelUsage.grok-4.7-build.inputTokens: 4382
    modelUsage.grok-4.7-build.outputTokens: 29
    modelUsage.grok-4.7-build.cacheReadInputTokens: 10112
    modelUsage.grok-4.7-build.cacheCreationInputTokens: 0
    modelUsage.grok-4.7-build.modelCalls: 1
    modelUsage.grok-4.7-build.costUSD: 0.013994
  empty objects / arrays:
    (none)
```

**What it shows:**

- **Grok reports usage.** It gives token counts under `usage`, a per-model breakdown under `modelUsage.<model>`,
  and its own dollar figure under `total_cost_usd`.
- **The overhead is large.** A one-word reply used 14,523 tokens, 10,112 of them cache reads. A routed Grok step
  costs about 14k tokens before it reads anything of the repo.

## What was built (the proposal below, as shipped)

The shipped shape differs from the proposal in four ways:

- **The provider file declares, and one library parses.** `provider-grok.sh` sets
  `PROVIDER_USAGE_SHAPE="envelope_v1"` instead of carrying its own parser, so every provider with the same envelope
  shares one tested parse.
- **Every field the answer carries is kept**, reasoning and total tokens included.
- **A field that is missing or malformed reads `"unknown"` on its own.** An answer with no usage at all, or an entry
  with no declaration, reads `"unknown"` (not `null`), the same word `cost` uses.
- **The vendor's dollar figure is carried as `vendor_reported_cost_usd`**, labelled as the vendor's own. It is never
  a limit (D24: limits are tokens), and `cost` stays `"unknown"`.

## What changes if usage is there (the proposal, before the run)

Only a confirmed shape becomes code, and it stays honest when the field is missing:

1. **The provider file declares where usage is.** `provider-grok.sh` gains an optional
   `provider_extract_usage <raw-file>`, which sets `PROVIDER_USAGE` to a compact
   `{"input_tokens":N,"output_tokens":N,"cache_read_tokens":N}` object from the confirmed paths. Each count is
   present only when the answer had it. A provider file without the function, or an answer without the fields,
   sets nothing.
2. **`lens-run.sh` and `write-run.sh` record it beside `cost`.** The `--out` JSON gains `usage` (the object, or
   `null` when nothing was read). `cost` stays `"unknown"`: no dollar figure is computed (limits are tokens, not
   dollars), and `"unknown"` still means what it means today whenever `usage` is null.
3. **No new trust.** The counts are the vendor CLI's own report, recorded as reported, never summed into Claude's
   own token ledger, and labelled with the provider so a host can show "Grok: N tokens in, M out (as reported by
   Grok)".
4. **Tests.** A stub-CLI case per shape (fields present, missing, non-numeric) in `test-lens-run.sh` and
   `test-write-run.sh`, plus the real answer's shape (scrubbed as above) as a fixture.
