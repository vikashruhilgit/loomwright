# Evidence: the validation gate reads a sub-package's `docs/evidence/`

The live case: run `automate-2026-12-09-005520`, lane L20, PR #1215. It parked at 2026-12-16T11:36:45Z
`validation_unrun`. At that time the PR head was `a954c73`, and the PR's only evidence file was
`selvedge/docs/evidence/read-only-and-ready.md` (added in `cc9425b`). That file's line 8 reads
`Verdict: PASS for 2026-11-23-100810-selvedge-read-only-mode-and-ready-check Validation 2`, and fenced run
output follows it. The lane's run file recorded the gate's line:

```
- validation-gate: unrun — V2 Running system — sample app: mentioned in the PR body without pasted output; the PR adds or changes no docs/evidence/*.md file — add `Verdict: PASS for 2026-11-23-100810-selvedge-read-only-mode-and-ready-check Validation 2` and the fenced output to the step's docs/evidence/ file in this PR
```

The lane then copied the file to the root `docs/evidence/selvedge-read-only-and-ready-v2.md` (`d179770`, 11:37:27Z)
to get past the gate.

## Replay against the real PR at the park-time head

`_lanes_ev_step` was called for step 2 of that item. The `gh` seam was the real `gh`, with one change: the
`pr view --json headRefOid,files` answer was pinned to the park-time state. That means `headRefOid` was set to
`a954c7315900401e99a4d445eb2ccc6a4e2e3a35` and the later root copy was dropped from `files`. Every listing and
content read went to GitHub at that sha. Old is `main` at v18.24.0; new is this branch.

```
old: NOT-RUN	the PR adds or changes no docs/evidence/*.md file — add `Verdict: PASS for 2026-11-23-100810-selvedge-read-only-mode-and-ready-check Validation 2` and the fenced output to the step's docs/evidence/ file in this PR
   gh pr view https://github.com/vikashruhilgit/loomwright/pull/1215 --json headRefOid,files
new: PASS	declared PASS with fenced output in selvedge/docs/evidence/read-only-and-ready.md
   gh pr view https://github.com/vikashruhilgit/loomwright/pull/1215 --json headRefOid,files
   gh api repos/vikashruhilgit/loomwright/contents/selvedge/docs/evidence?ref=a954c7315900401e99a4d445eb2ccc6a4e2e3a35
   gh api -H Accept: application/vnd.github.raw repos/vikashruhilgit/loomwright/contents/selvedge/docs/evidence/read-only-and-ready.md?ref=a954c7315900401e99a4d445eb2ccc6a4e2e3a35
```

The old reader prints the exact text the live gate wrote. The new one reads the sub-package file at the head and
finds the item's labelled PASS.

## The suite

Test file: `loomwright/scripts/test-automate-lanes.d/07-evidence-files.sh`, EV15 and EV13l to EV13n.

- Run with `evidence.sh` reverted to `main`: every EV15 leg fails, and EV15 prints the live text. The exception is
  EV15h, which pins paths that are still no candidate.
- Run with the fix, `bash loomwright/scripts/test-automate-lanes.sh --group 5`: every leg passes, the root-path legs
  EV1 to EV14 included. Each mutant turns its pin red.
