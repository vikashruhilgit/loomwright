# Dismissed finding: hostsOf passes a URL value to new URL without rejecting inner white space; the parser strips tabs an

## Status: proposed

- **Run:** automate-2026-12-09-005520-L22
- **Item:** .supervisor/requirements/2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1222
- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** MEDIUM
- **Reason dismissed:** escalated_unfixed
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> hostsOf passes a URL value to new URL without rejecting inner white space; the parser strips tabs and newlines, so text after them fuses into the emitted host. X_URL=http://host.example.com<TAB>secretssstab emits host 'host.example.comsecretssstab', and a quoted two-line value emits 'api.example.comsecretrrrline', in scan stdout, findings.json and the proposal's Found list. The previous round's code behaved the same; the input shape could not be tied to a plausible env file.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
