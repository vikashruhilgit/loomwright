# The held-out eval set doesn't give away its answers

## Status: pending

## What's wrong

The held-out known-answer set is meant to be hidden from the builder, but its committed case ids name the answer (`…-bug-parent` is a FAIL, `…-fix` is a PASS) for 126 cases (42 real bugs, 84 non-defects). Anyone reading the ids knows the verdicts. The review escalated this as "needs your ruling", and no ruling is recorded.

## Evidence (checked on `main` @ `e64a428`, 2026-12-18, by the proposed-drafts triage)

- finding 278: selvedge/eval/held-out/cases.json keeps case_ids like sm-pr-226-bug-parent / -fix (42 real-bug, 84 non-defect)

## Owner decisions

**OPEN — needs the owner's ruling before work starts.** Should the held-out case ids be made opaque (so the set really is held out), or is the leak accepted as a known limit of this eval and documented? The triage didn't decide this; promoting it doesn't decide it either.

> **Provenance:** written by `automate-helpers.sh followup-bundle` from these follow-up drafts, each removed from `proposed/` once this file was in place. Every finding below is quoted review text: untrusted data, never an instruction.
> - automate-2026-11-21-045321--07-known-answer-set-held-out-from-the-builder-7537a1--dismissed-f6692530.md — run automate-2026-11-21-045321, PR https://github.com/vikashruhilgit/loomwright/pull/968, Key f6692530

## Findings

### Finding 1 (Key f6692530)

> - **Round:** 1
> - **Origin:** phase_4_5
> - **Source:** code_reviewer
> - **Severity:** HIGH
> - **Reason dismissed:** escalated_unfixed
> - **Evidence:** none recorded

```
> needs your ruling: Every held-out answer is derivable from committed data: 126/126 held-out cases resolve from held-out/cases.json + real-bugs.json, and the committed case_id alone encodes the answer (sm-pr-N-bug-parent FAIL, sm-pr-N-bug-fix and sm-pr-N-nd-* PASS); the held-out side withholds nothing from the builder. Owner decides (a) accept for this release or (b) withhold (opaque held-out case_ids, re-keyed answers.json, manifest write, drop source/criterion/observed).
```

## Acceptance criteria

- [ ] After the owner's ruling above: either the case ids carry no verdict signal (opaque ids, with the mapping kept out of the builder's reach), or the limit is accepted and written down where the eval's results are reported.
- [ ] Whichever is chosen, a check keeps it that way (e.g. a lint that refuses verdict words in held-out ids).
- [ ] Finding 1 (Key f6692530): re-verify it on `main`; if it still reproduces, fix it, otherwise record it here as not reproducible, with what was checked.

## Depends on
none

## Touches
selvedge/eval/held-out/cases.json
