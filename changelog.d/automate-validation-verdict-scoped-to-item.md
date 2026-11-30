<!-- bump: patch -->
The /automate validation gate counts only an evidence-file verdict that belongs to the item it gates
The READY-park validation gate used to accept any `Verdict: PASS for Validation <n>` line in any
`docs/evidence/*.md` file the PR adds or changes, so an item that only modified a shared evidence file passed on
another story's verdict for the same step number (issue #1038). A verdict line may now name its item:
`Verdict: <PASS|FAIL|NOT-RUN> for <item> Validation <n>`, where `<item>` matches when its basename, after a leading
`./` and a trailing `.md` are stripped, equals the item file's stem, so the stem, the repo-relative path and the
path with `.md` all match. A line labelled for another item is ignored completely. An unlabelled line still counts,
but only in a file whose `changeType` in the PR's existing `gh pr view --json headRefOid,files` read is `ADDED`
(the single-item case every evidence file uses today); in a modified, renamed or `changeType`-less file it declares
nothing and the step's not-run text says `<path>: unlabelled verdict in a file this PR does not add — name the
item`. Every not-run remedy now names the labelled form with the item's stem. `validation-gate` and
`lane-readiness` share the one reader, so both read the same result. Limit: two items in different folders with
the same stem share a label. A labelled line's fenced output must be its own: the fence has to open after it and
before the next column-0 `Verdict:` line of any form or label, so another story's fence in a shared file never
stands in for it (a labelled PASS without one reads `declared but no output`). The rule is stated in `evidence.sh`, `readiness.sh`, `automate-lanes.sh`, the
`automate-helpers.sh` help row, the Supervisor readiness and user-story-writing Evidence rules, the automate-loop
merge-gate notes, the run-file schema and the automate-loop rationale; `test-automate-lanes.sh` part 07 gains the
EV14 item-scope and own-fence legs and their mutant pins, and the pinned remedy texts move to the labelled form.
