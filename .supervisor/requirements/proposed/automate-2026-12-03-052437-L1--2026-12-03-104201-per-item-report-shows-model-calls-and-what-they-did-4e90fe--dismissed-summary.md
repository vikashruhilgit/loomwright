# Dismissed findings below the tracking threshold: 2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did (6)

## Status: proposed

- **Run:** automate-2026-12-03-052437-L1
- **Item:** .supervisor/requirements/2026-12-03-104201-per-item-report-shows-model-calls-and-what-they-did.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1076
- **Decision:** follow-up

## Depends on
none

## Touches
unknown

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** a7943ac9

```
> The wait/poll regex scans the whole command, quoted text included, so `git commit -m "add --wait flag"` classifies as wait/poll (reproduced). `grep -rn "sleep 5"` correctly stays a look-up.
```

### Entry 2

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 26422aec

```
> dedup_by_msg_id takes a merged message's ts as the min across copies but its inst as `.[0].inst` (the first copy read, which depends on pi_cc_ids order); for a forked or resumed session the call-mix Instances, First-call context (mean) and look-up-after-look-up figures depend on read order.
```

### Entry 3

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** d4336fbe

```
> The classifier check in per_item_report only probes `{name: "Read"} | call_kind`, which never reaches ck_bash; a module whose Bash regex throws would pass and every Bash call would quietly read as `other` with no call_kinds_unreadable note.
```

### Entry 4

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 2f29a526

```
> ck_strip strips a leading `(` only when whitespace follows it, so a subshell like `(cd x && bash scripts/test-x.sh)` keeps `(cd` as its first word and reads as other.
```

### Entry 5

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 39257c4d

```
> A header comment line begins with the word 'shellcheck/eslint/...', which shellcheck parses as a directive (SC1073/SC1072 parse error), so it checks nothing else in the file; shellcheck is not a CI gate.
```

### Entry 6

- **Round:** 2
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 9d9ea790

```
> ck_writes_file treats an unquoted comparison as a redirect: 'if (( n > 3 )); then echo hi; fi' classifies as edit/write, and '[[ $a > $b ]]' would too.
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
