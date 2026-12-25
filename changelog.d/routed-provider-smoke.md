<!-- bump: minor -->
A hand-run smoke test shows whether a provider can really fill the code-writing seats
`scripts/smoke-routed-provider.sh <provider>[:<model>]` prints a plan and spends nothing. With `--spend` and a typed
confirmation at a terminal, it routes every write seat to that provider and runs one tiny fixed item in a throwaway
clone: Supervisor's worker edit, a Phase 4.5 fix forced by a clone-local review rule, then a planted defect for the
review drain to fix. It ends with a per-seat report (provider, model, write status, changed files, time per edit, who
wrote each commit) and one `SMOKE_RESULT: PASS` or `FAIL` line with named reasons, judged by the separate
`scripts/smoke-routed-provider-judge.sh`. It closes its own PR, deletes only the branch it created, and never merges.
What it cannot clean up, or cannot safely tell is its own (its branch diverged from the clone's copy, or existed before
the run), it leaves alone and names as `cleanup_failed:<pr-url|branch>` to check by hand.
`loomwright/docs/PROVIDER_ROUTING.md` §"Supported providers for write seats" now says a provider counts as supported
for write seats only with a recorded passing run; no provider has one yet. The script is never run in CI; its offline
self-test, `loomwright/scripts/test-smoke-routed-provider.sh`, uses stubs only. This change was built and tested
offline only: no live smoke run was made.
