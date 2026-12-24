# Dismissed finding: CONTENT_WORD_FORMS for *auth* omits the British negated form unauthoris*

## Status: proposed

- **Run:** automate-2026-12-17-202218-L28
- **Item:** .supervisor/requirements/archive-gaps-2026-12-21/2026-12-21-231601-risk-classifier-content-rules-match-whole-words-not-letters-inside-words.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1305
- **Round:** 4
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** already-addressed: the form, its MUST row and its QM19 control are on the current branch
- **Evidence:** loomwright/scripts/classify-risk.sh:190 (unauthoris* in CONTENT_WORD_FORMS); loomwright/scripts/test-classify-risk.sh:1514 (QM19)
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> CONTENT_WORD_FORMS for *auth* omits the British negated form unauthoris*
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
