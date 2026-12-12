# plain-language-reports — do the owner-facing final reports read in plain words?

A deterministic, model-free scorer for captured final reports of the commands that follow
[`skills/plain-language/SKILL.md`](../../skills/plain-language/SKILL.md). It scores each captured report on four fixed
criteria. Run it over reports captured before a wording change and again over reports captured after it, and
compare the two averages. No LLM judge is involved and nothing is sent anywhere, so the scores are reproducible:
the same report and the same glossary always give the same score.

The scorer is **advisory**. It always exits 0 (2 on a usage error only) and no CI job or merge gate reads its
scores. CI runs only its selftest, which checks that the scorer still scores the way this README says.

## The command

Run it from the repository root:

```bash
bash loomwright/evals/plain-language-reports/lib/score.sh                     # the committed before-set
bash loomwright/evals/plain-language-reports/lib/score.sh <samples dir>       # any other set
bash loomwright/evals/plain-language-reports/lib/selftest.sh                  # the model-free selftest
```

Output, one row per sample in name order, then two summary lines:

```
<sample> <N>/4 outcome_first:<0|1> decision_stated:<0|1> terms_explained:<0|1> details_kept:<0|1>
<sample> NOT_SCORED <reason>
average: <x.xx>/4
not_scored: <n>
```

- `average` covers the scored rows only. It reads `average: n/a` when no row was scored.
- A `NOT_SCORED` row is never a pass and never enters the average. Its reason is one of:
  - `glossary_unreadable`: the glossary is missing, is not JSON, or lacks the decision label, the details label
    or a `terms` array. Every row of that run is then `NOT_SCORED`.
  - `empty_report`: `report.md` is missing or holds only blank lines.
  - `no_keep_list`: `keep.txt` is missing or holds only blank lines.

## The four criteria

Each criterion is worth one point. It starts at 0 and is set to 1 only when it holds.

| Criterion | Holds when |
|---|---|
| `outcome_first` | the report has a non-empty summary above its first `Details` heading, and that summary carries no `<path>:<digits>` reference, no `PARK:` line and no `*_RESULT` token |
| `decision_stated` | that summary has a line that starts with the decision label and has some text after it (`none` counts) |
| `terms_explained` | every glossary term in the report's prose has, at its first occurrence, its plain phrase or a parenthetical of two or more words on the same line. Machine-read text, which the rule keeps byte-identical, is skipped: lines that open with `PARK:`, fenced blocks, and `*_RESULT` blocks (a line that is only a `<NAME>_RESULT` token — optionally followed by `:`, or as a heading such as `## REVIEW_HEAL_RESULT` — through the first blank line after its body; blank lines straight after the opener are skipped, and a fenced block there is the body). A bullet, sentence or heading that names a result block among other words is prose |
| `details_kept` | every must-keep literal in `keep.txt` appears in the report |

The scorer reads the decision label, the `Details` heading name and the term list from
[`skills/plain-language/glossary.json`](../../skills/plain-language/glossary.json), through `jq`. That file is their
only home, and neither this README nor the scorer restates them. Set `PLAIN_LANGUAGE_GLOSSARY=<file>` to score
against another glossary (the selftest does this).

`details_kept` is there so that a report cannot score well by dropping detail. A plain report that leaves out the PR
link or the failing check's name loses that point. The selftest pins this: a sample that is otherwise perfect but
lacks one must-keep literal scores exactly 3/4.

## Layout

```
lib/score.sh         the scorer (bash + jq)
lib/selftest.sh      the model-free selftest; every fixture lives in a `mktemp -d` dir
samples/before/<command>/report.md   a real final report captured before the change
samples/before/<command>/keep.txt    its must-keep literals, one per non-blank line
```

CI runs the selftest through `loomwright/scripts/test-plain-language-eval.sh`. Its last leg also scores the committed
sample sets under the real glossary and fails if any committed sample comes out `NOT_SCORED`.

## Adding a sample

1. Copy the report exactly as the owner saw it: the last message of a real session on this repository. Replace every
   home path with `<home>`. Read it through before committing, because this repository is public: nothing private
   and nothing from another project.
2. Save it as `samples/<set>/<command>/report.md`, where `<set>` is `before` or `after`.
3. Write `keep.txt` with the details the owner needs from that report: the PR link, the head commit, a check name,
   a result-file path. Use literals that the report itself contains, one per line.
4. Run `score.sh samples/<set>` and record the printed rows in
   [`docs/evidence/plain-language-readability.md`](../../../docs/evidence/plain-language-readability.md).

Only capture real reports. A report written by hand to show what an "after" report would look like is not a
sample, and it is never fed to the scorer.

## Honest limits

- **It matches text patterns. It does not read for meaning.** A summary can pass every check and still be hard to
  follow. The criteria catch the failures this change targets: outcome buried under detail, no stated decision,
  unexplained internal terms, dropped details.
- **Term matching is whole-word, with an optional plural `s`.** `-` and `_` count as word characters, so
  `lane-launch` does not match `lane`. Inflected forms such as `parked` or `healing` are not matched. Terms marked
  `case_sensitive` in the glossary (for example `READY`) match only in that case.
- **The parenthetical check is line-level.** Any parenthetical of two or more words on the first-occurrence line
  counts as the explanation, even if it explains a different word on that line.
- **Machine-read text is found by its shape only.** A `PARK:` line, a fenced block and a block whose first line is
  only a `<NAME>_RESULT` token (bare, with a `:`, or as a heading) are skipped by `terms_explained`. The opener is
  matched on the raw line, so a bulleted or backticked `PARK:` and a line that names a result block among other
  words are read as prose. The block ends at the first blank line after a body line (a fenced block straight after the opener is the body), so an opener followed by a blank
  line and then a prose paragraph reads that paragraph as the block's body. An unfenced block without that opener (a bare `AUTONOMOUS_RUN` summary) is also read as
  prose.
- **The `<path>:<digits>` check is a pattern.** A host with a port (`example.com:443`) also matches it. A time of day
  (`10:30`) does not.
- **A report with no `Details` heading has no summary**, so it scores 0 on `outcome_first` and on
  `decision_stated`, even if a plain sentence opens it. Reports written before the rule existed score that way.
  The heading must be a Markdown `#` heading whose text is exactly the label (`## Details`, `### Details`). A
  bold line or `## Details:` does not count.
- **A row's first field is the sample's directory name.** Use names without spaces.
- **The sample set is small:** one capture per command, and only for commands that have a real capture.
