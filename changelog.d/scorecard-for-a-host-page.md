<!-- bump: minor -->
feat(scorecard): the feature scorecard says what each feature is, whether it is on, and whether it helps, in plain words
`build-feature-scorecard.sh --json` gains fields a host app can show without scoring anything itself. Each feature
now has a plain name and description, its on/off/unknown state read from the checkout's own setting, an activity
value that tells switched off, never ran and no data yet apart, a separate plain verdict (helping, not helping or not
enough data, with its counts and reason), counts per month, and a pointer to the set of runs it was counted from.
Helping needs at least 3 catches in at least 5% of 20 or more runs; not helping needs a lower rate over 60 or more
runs; anything else is not enough data, and the rule is printed in the output. Runs that could not have caught
anything, such as a benchmark with no earlier score, are left out of that verdict, and the risk check and the
set-aside findings list get none because their count is not a catch. Each run has a short hashed id, the same in
every checkout of a repo, so a host can see that two checkouts hold the same runs. Existing fields, verdict strings
and the markdown table are unchanged, except that a run whose summary says the second reviewer was off no longer
counts as a run of it.
