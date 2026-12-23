<!-- bump: patch -->
gate-auto never auto-answers a merge, push or review gate, whatever catalog it is given
`loomwright/scripts/gate-auto.sh` now holds its own `never_auto` rule, checked before the catalog's `not_auto`
tier check: a named merge / review / Phase 4.5 code (`GA_NEVER_AUTO_CODES`), a code part such as `PUSH`, `PRS` or
`HEAL` (`GA_NEVER_AUTO_TOKENS`, the code split on any non-alphanumeric character), or a row or offered label holding
a word such as merge, merging, push, PRs, comment or reviewed (`GA_NEVER_AUTO_WORDS`, whole word, any case, any
non-alphanumeric character or byte a word boundary, inflections listed, judged byte-wise under `env LC_ALL=C` whatever the caller's locale) makes `decide` print `ask never_auto`, so a mistaken or substituted
`auto` catalog row can no longer print `answer merge-and-continue`, and `record` refuses to write an `auto-answered`
line for such a code or label (stderr, nothing written, exit 0). `destructive` now also fires when the row's `!`
label holds a `GA_DESTRUCTIVE_WORDS` word, with no caller flag. The three `LOOMWRIGHT_GATE_AUTO_*` environment seams
are gone: `lane-policy.sh`, `classify-risk.sh` and `automate-helpers.sh` always run from the script's own directory.
The four real `auto` rows answer exactly as before; `test-lane-policy.sh` gains the (gx) group, whose (gx1) leg walks
the real catalog so a future `auto` row the exclusion would catch fails CI, plus a mutation control per part.
