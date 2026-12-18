---
name: plain-language
description: How to word a final report or a question for the owner — outcome and decision first, in everyday words, with every technical item kept under Details. Read at report time by the commands that point here.
version: "1.0.0"
lastUpdated: "2026-12"
---

# Plain Language

The owner should not need the plugin's internal words to follow a report or answer a question. This rule says how to word what the owner reads. It changes wording only, never what is reported.

## The report shape

A final report opens with a short summary in everyday words, then a heading named `Details`:

```markdown
Done: <what happened, in a sentence or two>
Not done: <what is left or failed, or "nothing">
Your decision: <what the owner must decide and what each choice leads to, or "none">

## Details
<every technical item>
```

- The three labels and the heading name are the ones in `glossary.json` `.labels`. Use them exactly, in this order, each label at the start of its own line.
- Keep the summary to a few lines. No tables.
- `Your decision:` is always there. Write `none` when nothing waits on the owner.
- Nothing technical goes in the summary: no `path:line` references, no task or item ids, no status codes, no result-block names, no `PARK:` lines. Say what they mean instead ("the review found two problems in the login code").
- Everything technical goes under `Details`: file paths, PR links, check names, ids, status codes, commands to run. A plain summary never drops a detail; a link or check name the owner needs is still under `Details`.

## Internal terms

The plugin's own words are listed in `glossary.json` `.terms`. When a report or a question shows one of them to the owner, on its first appearance anywhere in the text:

- look the term up in `glossary.json` and write its `plain` phrase instead, or
- keep the term and explain it in a few words, in parentheses, on the same line.

After that first appearance the term may be used as is. A term marked `case_sensitive` matches only in that exact case. A question follows the same rule: its text and each option say in everyday words what happens; an internal term, if any, goes in parentheses. The same rule binds the fixed text hook scripts print, checked in CI by `scripts/check-plain-language.sh`.

## What is never rewritten

- **Machine-read text stays byte-identical.** Result blocks (`*_RESULT`), run files, `PARK: <code>` lines, log lines, telemetry, start-of-session messages, park notices, question headers and any other text a script or hook parses are printed exactly as their own contract defines them. Never translate, reword or reorder them; they go under `Details` or where their contract puts them. Start-of-session messages are the one owner-facing case: relay them verbatim, but their source wording is written plain, and `scripts/check-plain-language.sh` stops new unexplained terms in hook-script and start-of-session text.
- **An exact-wording rule wins.** Where another prompt says to show text verbatim (for example the `/setup` memory disclosure: "Show it verbatim — do not paraphrase"), show it verbatim. This rule never paraphrases that text; a plain sentence may go before or after it.
- **Output printed "as is" stays as is.** When a command says to print a script's output as is, print it unchanged under `Details` and write the summary above it.
