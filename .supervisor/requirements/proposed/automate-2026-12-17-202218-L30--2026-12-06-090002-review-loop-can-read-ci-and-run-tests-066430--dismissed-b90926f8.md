# Dismissed finding: The retry-once-as-a-plain-command rule is enforced only by the fix worker following its prompt

## Status: proposed

- **Run:** automate-2026-12-17-202218-L30
- **Item:** .supervisor/requirements/2026-12-06-090002-review-loop-can-read-ci-and-run-tests.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1312
- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** invalid: informational only, the reviewer states it is not a new gap and names no change to make; the prompt rule itself is present
- **Evidence:** loomwright/skills/review-heal/SKILL.md:495
- **Decision:** undecided

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> The retry-once-as-a-plain-command rule is enforced only by the fix worker following its prompt
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
