<!-- bump: minor -->
Plain-language owner reports: one shared rule and one glossary
A new `plain-language` skill says how a final report or a question for the owner is worded: it opens with a short
summary in everyday words (`Done:`, `Not done:`, `Your decision:`, `none` allowed) above a `Details` section that
keeps every technical item, and an internal term is replaced by its plain phrase or explained on its first
appearance. The term list lives in one file, `skills/plain-language/glossary.json`, which both the rule and scripts
read; the rule restates no mapping. `/automate`, `/review-pr`, `/supervisor`, `/autonomous`, `/backlog` and
`/janitor` each gain one line that points their final report at the rule, and `skills/agent-output/SKILL.md` puts
the plain summary above its five sections, with file:line references, task ids and status codes kept in the
sections. Machine-read text (result blocks, run files, `PARK:` lines, logs, question headers) is never rewritten,
and an exact-wording rule elsewhere, such as the `/setup` memory disclosure, wins over this one. The `automate`,
`janitor` and `agent-output` size ceilings are raised to measured + ~10% and the new skill gets its own.
