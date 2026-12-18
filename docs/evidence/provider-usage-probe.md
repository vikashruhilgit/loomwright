# Evidence — does a provider CLI report token usage? (`provider-usage-probe.sh`)

**Status: prepared, not run.** It needs one real Grok call, and Grok is not logged in on the owner's machine yet.
The owner has agreed to that one call once Grok is logged in. Until it has run, nothing in `lens-run.sh` or
`write-run.sh` changes.

## Why

`lens-run.sh` and `write-run.sh` record a routed step's `cost` as `"unknown"`. `lens-run.sh`'s header says no
provider CLI reports usage. But Grok is already called with `--output-format json` (`provider-grok.sh`'s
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

_Not run yet._

## What changes if usage is there (a proposal, not code)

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
