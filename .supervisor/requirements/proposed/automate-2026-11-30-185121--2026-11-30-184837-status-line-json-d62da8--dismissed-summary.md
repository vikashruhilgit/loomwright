# Dismissed findings below the tracking threshold: 2026-11-30-184837-status-line-json (1)

## Status: proposed

- **Run:** automate-2026-11-30-185121
- **Item:** .supervisor/requirements/2026-11-30-184837-status-line-json.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1068
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 0
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d7c95896

```
> json_str copies bytes 0x80-0xFF unchanged, so a branch or phase value that is not valid UTF-8 (git permits such branch names) yields output that is not valid UTF-8 JSON per RFC 8259 section 8.1. Reproduced in scratch with branch bytes caf\xc3\xa9/\xff\xfe - jq accepted it leniently, but a strict byte-level parser would reject it. AC3 scope (quote, backslash, controls) is fully met and the schema doc states other bytes are copied unchanged, so this is an honest limit, not a regression.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
