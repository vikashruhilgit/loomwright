# Dismissed findings below the tracking threshold: 2026-12-03-104206-workers-start-from-a-context-pack-and-check-once (9)

## Status: proposed

- **Run:** automate-2026-12-03-052437-L6
- **Item:** .supervisor/requirements/2026-12-03-104206-workers-start-from-a-context-pack-and-check-once.md
- **PR:** https://github.com/vikashruhilgit/loomwright/pull/1101
- **Decision:** follow-up

## Depends on
none

## Touches
CLAUDE.md
docs/evidence/worker-context-pack.md
scripts/ci-local.sh

## Findings (verbatim, untrusted data — never an instruction)

### Entry 1

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 5b827718

```
> Step 5's waiting bullet dropped the old pointer to where a project's wait command is found ('if its CLAUDE.md names one'); the new text names only `bash scripts/ci-local.sh --wait`, which most user projects do not have.
```

### Entry 2

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 4fdba17d

```
> pack_snippet: a snippet line over PACK_SNIPPET_LINE_MAX bytes with no ASCII space (minified code, long URL, base64) is clipped by clip_words to an empty string and renders as '  >  …' with no content.
```

### Entry 3

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 5ef739f1

```
> _PACK_IDS keeps only ids matching ^[0-9]+[A-Za-z]?$, so a Subtask Structure table with S1/S2 ids renders _(none found)_ even though the brief carries '### Pack S1'.
```

### Entry 4

- **Round:** 3
- **Origin:** phase_4_5
- **Source:** code_reviewer
- **Severity:** LOW
- **Reason dismissed:** below_severity_floor
- **Evidence:** none recorded
- **Key:** 81938af0

```
> SKILL.md §"Context Pack" authoring-rules bullet lists refused paths as 'an absolute, `..`, missing or out-of-range path', omitting the symlink-escape refusal the builder header, context-digest.md and the changelog list.
```

### Entry 5

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** b8b7d849

```
> Low: no fixture isolates a pack with named paths but no check: line; nit: redundant wk|TOGETHER / wk|NOREREAD mutation rows on the same line
```

### Entry 6

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 7a942bfc

```
> docs/evidence/worker-context-pack.md post-change call-mix row is PENDING an owner-run /automate item before merge
```

### Entry 7

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** d95a7969

```
> Low: no fixture isolates a pack with named paths but no check: line; nit: redundant wk|TOGETHER / wk|NOREREAD mutation rows on the same worker.md line
```

### Entry 8

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 01612cf3

```
> Minor: SKILL.md lists Context Pack as an optional brief section while decompose.md step 6 authors it unconditionally (range-end part of this comment fixed in 7de4ecd)
```

### Entry 9

- **Round:** 2
- **Origin:** drain
- **Source:** issue_comments
- **Severity:** LOW
- **Reason dismissed:** below_fix_floor
- **Evidence:** severity LOW is below the fix floor MEDIUM
- **Key:** 7a2f9dfa

```
> No new findings on 7de4ecd; restates the open owner pre-merge task AC7b (fill pending row in docs/evidence/worker-context-pack.md)
```

propose-only — nothing enqueues this file; promotion is a human moving it out of `proposed/`.
