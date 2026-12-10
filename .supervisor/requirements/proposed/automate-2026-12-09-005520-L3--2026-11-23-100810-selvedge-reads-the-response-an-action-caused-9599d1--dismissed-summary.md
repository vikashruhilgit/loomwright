# Dismissed findings below the tracking threshold: 2026-11-23-100810-selvedge-reads-the-response-an-action-caused (5)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L3
- **Item:** .supervisor/requirements/2026-11-23-100810-selvedge-reads-the-response-an-action-caused.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1135
- **Decision:** follow-up

## Depends on
none

## Touches
selvedge/lib/plan-validate.mjs
selvedge/lib/runner/action-responses.mjs
selvedge/lib/snapshot.mjs

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 5db19493

```
> A request is tagged with the current action when Node receives the Playwright 'request' event (selvedge/lib/runner/action-responses.mjs), so a request action i set off can be tagged i+1 and a later wait_response could catch the earlier action's response
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** f9e1f6e2

```
> lintReplyReads (selvedge/lib/plan-validate.mjs) accepts a response_set_cookie read whose only reply source is a request step, although that read always returns null there
```

### Entry 3

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 1ca15022

```
> encodedForms path forms (selvedge/lib/snapshot.mjs) miss values containing an ASCII tab or newline, which Chromium strips from the URL; a value holding ? or # leaves its prefix in the path
```

### Entry 4

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 98d18840

```
> The selvedge 0.13.0 CHANGELOG entry does not mention that encodedForms (shared by snapshot, run evidence and trace redaction) gained path forms
```

### Entry 5

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** bf97c52e

```
> When the first wait_response candidate is still pending at the deadline and a different wildcard match was refused by the route guard, wait() throws GuardRefusal (BLOCKED) instead of NOT_VERIFIABLE no_value_read; the block lookup matches on URL only
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
