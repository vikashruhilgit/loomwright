<!-- bump: minor -->
feat(run-steps): one report says how each step of a run did, against a written rule
`build-run-steps.sh --json` has one row for each of the eight steps of a run, from reading the requirement to the
merge: what it is for, how often it finished, failed, was skipped or was repeated, its time and tokens where they are
known, and whether that is as expected. The rules are data in `docs/run-steps.json`; their limits are a judgement and
can be changed there. What was not recorded reads "no data" or "unknown", never 0. It is published as the cockpit
report `run-steps`. It only reads: it writes nothing and does not touch a run.
