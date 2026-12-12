# Dismissed finding: prose_of() regression from 6352e3d0: a fenced block after a *_RESULT opener never moves the block to

## Status: proposed

- **Run:** automate-2026-12-09-005520-L9
- **Item:** .supervisor/requirements/2026-11-13-220040-plain-language-rule-and-glossary.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1171
- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** HIGH
- **Reason dismissed:** escalated_unfixed
- **Evidence:** none recorded
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> prose_of() regression from 6352e3d0: a fenced block after a *_RESULT opener never moves the block to 'body seen', so the first prose paragraph after the fence (or a heading straight after the opener) is hidden from terms_explained (4/4 where d990735e gave 3/4)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
