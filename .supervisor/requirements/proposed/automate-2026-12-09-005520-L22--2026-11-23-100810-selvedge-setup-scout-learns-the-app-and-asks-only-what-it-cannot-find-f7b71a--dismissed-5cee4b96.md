# Dismissed finding: profile.json's `declined` key would appear in the planner prompt (noted as a pre-existing wrinkle, n

## Status: proposed

- **Run:** automate-2026-12-09-005520-L22
- **Item:** .supervisor/requirements/2026-11-23-100810-selvedge-setup-scout-learns-the-app-and-asks-only-what-it-cannot-find.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1222
- **Round:** 1
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** already-addressed: the declined list moved out of profile.json into .selvedge/setup-answers.json, which the planner never reads
- **Evidence:** commit 43c86e07; selvedge/lib/setup.mjs:919 writes declined to setup-answers.json only
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> profile.json's `declined` key would appear in the planner prompt (noted as a pre-existing wrinkle, not a finding)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
