# Dismissed findings below the tracking threshold: 2026-11-13-220040-plain-language-rule-and-glossary (13)

## Status: proposed

- **Run:** automate-2026-12-09-005520-L9
- **Item:** .supervisor/requirements/2026-11-13-220040-plain-language-rule-and-glossary.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1171
- **Decision:** follow-up

## Depends on
none

## Touches
loomwright/skills/SKILLS_INDEX.md

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 67b9b2a1

```
> The changelog fragment describes only the rule, glossary and wiring; it omits the readability eval and the evidence file
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** cf4da35c

```
> score.sh --help printed header lines 2-32 and cut the HONEST LIMITS sentence off mid-way
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** nit
- **Evidence:** none recorded
- **Key:** 7ad5fb5e

```
> check-prompt-history-refs.sh prints 'lower the baseline: loomwright/skills/SKILLS_INDEX.md 22 -> 21'
```

### Entry 4

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 18e7bf25

````
> A fence closes on any line starting with ``` or ~~~ regardless of the opening fence
````

### Entry 5

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 632acc15

```
> plain-language/SKILL.md names glossary.json by bare filename, not ${CLAUDE_PLUGIN_ROOT}/skills/plain-language/glossary.json
```

### Entry 6

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d9ae9060

```
> The *_RESULT opener pattern rejects an ATX heading with closing hashes ('## REVIEW_HEAL_RESULT ##')
```

### Entry 7

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 4f13db17

```
> No selftest case exercises the CRLF branches, --help, or the two-argument usage error
```

### Entry 8

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 36405e26

```
> score.sh's HONEST LIMITS header list no longer matches the README's Honest limits (the opener + blank + paragraph limit was added to the README only)
```

### Entry 9

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 5b9e10d7

```
> Non-blocking notes: #1166 entanglement in the diff, thin backlog.md token headroom, unused glossary schema_version, evidence-doc requirement-ID vs Closes-ID mismatch
```

### Entry 10

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** e639a4dc

```
> Restates r1-2's four non-blocking notes as still open; no new issue in d990735e
```

### Entry 11

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 450bd34d

```
> Non-blocking notes: #1166 entanglement, thin backlog.md token headroom, unused glossary schema_version, evidence-doc requirement-ID mismatch
```

### Entry 12

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 11263f11

```
> Restates r2-2's four non-blocking notes; no new issue in d990735e
```

### Entry 13

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 9e10973a

```
> Minor: plain-language/SKILL.md quotes the /setup verbatim rule short (drops 'summarise or shorten it'); diff also carries #1166 host-limits hunks via the lane-serialization merge 7d9e1476 (by design, not a defect)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
