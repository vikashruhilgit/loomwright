# Plain-language final reports: readability before and after

The before-scores are measured. The after-scores are not, and are pending for the owner: no report was captured
from a live session with this change installed. This file therefore carries no verdict line for requirement
`2026-11-13-220040-plain-language-rule-and-glossary` Validation 3 or Validation 4. The owner earns each line by
running the steps in §"After scores" and §"Live report excerpt".

The scorer is `loomwright/evals/plain-language-reports/lib/score.sh`, which is deterministic and model-free. Its
criteria and limits are in `loomwright/evals/plain-language-reports/README.md`. It reads its labels and terms from
`loomwright/skills/plain-language/glossary.json` as committed in `d051f150`, the commit that adds the rule and the
glossary.

## Before scores

**Samples.** Real final reports from runs on this repository, captured before the rule existed. Each one is the
last message of that session's main thread, copied verbatim into `samples/before/<command>/report.md`. The
copies contained no home paths, so the `<home>` substitution changed nothing. Each was read through for private
content and for content from other projects before commit; none was found.

| Sample | Command | Source |
|---|---|---|
| `automate` | `/automate` | lane L8's `/automate` session of wave `automate-2026-12-09-005520`, ending 2026-12-12 (PR #1166) |
| `review-pr` | `/review-pr` | lane L8's `/review-pr --until-mergeable` drain of PR #1166, 2026-12-11 |
| `supervisor` | `/supervisor` | lane L8's `/supervisor` run that opened PR #1166, 2026-12-11 |

There is no before-sample for `/autonomous`, `/backlog` or `/janitor`. None of the session transcripts from this
repository's checkouts contains a run of those three commands, so there was nothing real to capture. They are
missing, not `NOT_SCORED`: a sample that does not exist is never fed to the scorer.

Each sample's `keep.txt` lists details the owner needs from that report: the PR link or number, the head commit,
a check name, the result-file path or the follow-up command.

Command run (from the repository root):

```bash
bash loomwright/evals/plain-language-reports/lib/score.sh loomwright/evals/plain-language-reports/samples/before
```

Output, as printed:

```
automate 1/4 outcome_first:0 decision_stated:0 terms_explained:0 details_kept:1
review-pr 1/4 outcome_first:0 decision_stated:0 terms_explained:0 details_kept:1
supervisor 1/4 outcome_first:0 decision_stated:0 terms_explained:0 details_kept:1
average: 1.00/4
not_scored: 0
```

**NOT_SCORED:** none. All three before-samples were scored.

**Why each lost three points.**

- `outcome_first` and `decision_stated`: none of the three reports has a `Details` heading, so none has a summary
  set apart from the details, and none has a `Your decision:` line.
- `terms_explained`: each report uses an internal term without explaining it the first time:
  - `automate`: "lane" on its first line;
  - `review-pr`: "READY" and "drain" on its first line;
  - `supervisor`: "fragment" ("a changelog fragment").
- All three kept every must-keep detail.

## After scores

**Not captured.** No after-sample exists, so nothing was fed to the scorer and there is no scorer output to show.
No `samples/after/` directory is committed.

The worker that built this eval did not start a live session with the changed plugin. That would have meant a
nested `claude` session spending the owner's credential and running `/backlog` or `/review-pr` against this lane's
live run state, which a background worker must not do on its own.

**Pending for the owner.** In a session with the changed plugin installed (for example
`claude --plugin-dir ./loomwright`), run `/backlog` and, if possible, `/review-pr`, `/automate` and `/supervisor` on
this repository. For each run:

1. Copy its final report into `samples/after/<command>/report.md`. Replace home paths with `<home>` and read it
   through for private content.
2. Write its `keep.txt`.
3. Run `bash loomwright/evals/plain-language-reports/lib/score.sh loomwright/evals/plain-language-reports/samples/after`.
4. Paste the printed output here in a fence.

Write the Validation 4 verdict line above that fence only if at least one after-sample was actually scored.

## Live report excerpt

**Not captured.** No live session with this change installed was started from the worker's environment, for the
reason given under §"After scores". There is no excerpt, so this file carries no Validation 3 verdict line.

**Pending for the owner.** Run `/backlog` (or `/review-pr`) with the change installed. Quote the first lines of its
final report here: the outcome and the decision in everyday words, with internal terms only where they carry a
short explanation. Then add the Validation 3 verdict line above the quote.
