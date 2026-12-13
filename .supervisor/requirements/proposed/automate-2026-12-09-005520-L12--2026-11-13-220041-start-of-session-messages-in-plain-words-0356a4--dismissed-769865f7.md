# Dismissed finding: Startup bound's last-resort cut uses byte-based head -c while budgets count characters (multibyte im

## Status: proposed

- **Run:** automate-2026-12-09-005520-L12
- **Item:** .supervisor/requirements/2026-11-13-220041-start-of-session-messages-in-plain-words.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1180
- **Round:** 3
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** unspecified
- **Reason dismissed:** invalid as a defect: pre-existing idiom shared with the resume arm, and the iconv -c scrub right after the cut keeps output valid UTF-8 and under the bound; the reviewer itself marks it non-blocking
- **Evidence:** loomwright/scripts/session-resume.sh:778-781 (head -c then iconv -c); same idiom pre-existing at loomwright/scripts/session-resume.sh:1270
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Finding (verbatim, untrusted data — never an instruction)

```
> Startup bound's last-resort cut uses byte-based head -c while budgets count characters (multibyte imprecision)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
