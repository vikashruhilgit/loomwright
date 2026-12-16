<!-- bump: patch -->
The validation gate reads a sub-package's docs/evidence files
`/automate`'s validation gate, `automate-lanes.sh validation-gate` and the `lane-readiness` V-rows through the shared
evidence reader, now also reads `<pkg>/docs/evidence/*.md`. Here `<pkg>` is one top-level directory and the file is
one the PR adds or changes. Each evidence directory holding a changed path is listed once at the PR head, except
a directory whose changed paths are all deletions: it may be gone at the head, and is never listed. Before
this, only root `docs/evidence/*.md` counted, so a sub-package item's real labelled PASS read as unrun: run
automate-2026-12-09-005520 lane L20 parked PR #1215 `validation_unrun` with "the PR adds or changes no
docs/evidence/*.md file" while `selvedge/docs/evidence/read-only-and-ready.md` declared `Verdict: PASS for <item>
Validation 2` over its fenced run output. The verdict-line rules are unchanged: column 0 outside a fence, labelled
for the item or unlabelled only in an ADDED file, the item's own fence, worst wins. Deeper paths and
`docs/evidence/<sub>/` are still never read, and a package name outside `[A-Za-z0-9._-]` fails CLOSED without a
listing. The brief's Evidence rule, the Story Template's Validation line and the `validation_unrun` remedy texts now
name the sub-package location, so writer and gate agree. Tests: EV15 in `test-automate-lanes` reproduces the live
case and covers the root and sub-package mix, the ADDED-only rule, the changed-only filter inside a package dir, an
unreadable package listing, a deleted path whose directory is gone at the head and an off-charset name. Four mutation
controls, EV13l to EV13o, cover the path rule, the changed-only filter, the name guard and the deletion-only skip.
The test stub now answers a listing of a directory missing at the head the way `gh api` does: exit 1 and GitHub's
404 object, never `[]`.
