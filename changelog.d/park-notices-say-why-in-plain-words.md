<!-- bump: minor -->
When an /automate item stops, the owner is told why in plain words
Every park code the scripts can stop an /automate item with now has one plain sentence saying why it stopped and
what the owner can do, in the new list `loomwright/skills/plain-language/park-reasons.json`, looked up by the new
`loomwright/scripts/park-plain.sh` (the sentence first, then the original text verbatim; a code with no sentence,
or a missing list, falls back to a generic sentence, and the script always exits 0). `automate-next-step.sh` adds
that sentence to a park instruction that carries a park code as a new, additive `why` field (the merge-park, the
token-ceiling park, the GATE park and the decide-step parks after it; `message` and every other key unchanged), and
the `awaiting_merge` desktop notification after a merge-gate park keeps its words and appends the sentence; it also
hands the sentence to `notify-desktop.sh` as a `why` field, so a banner that would pass the 200-character cap shows
the sentence first (only for `automate_park` notifications whose text ends with that `why`; every other banner is
unchanged).
`/automate` shows `why` first and keeps the raw message and `PARK:` line under Details. The new
`test-park-plain.sh` harvests the codes from the scripts and fails the moment one has no sentence.
