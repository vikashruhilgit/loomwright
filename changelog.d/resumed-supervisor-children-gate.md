A resumed Supervisor's FINALIZE children check reads the killed session's log
After `/automate --resume` resumed a killed Supervisor phase with `--continue`, FINALIZE stopped with a false
`children_unsettled` for every worker that finished before the kill, because `check-children-settled.sh` read only
the resumed session's log and the multi-log read covered lane checkouts alone. A killed-then-resumed sequential run
could not reach a PR without `--skip-children-check`. The check now also reads, as terminal evidence only, the other
logs in the session log's own dir that hold a row for one of the job's recorded workers (the `--expect-id` ids, or
`--agent-id`'s id); host mode reads them only from a private gate dir. The ids checked never grow, so a recorded
worker with no terminal row anywhere still fails the gate. The output gains an additive `job_logs: N`. Suite:
`test-resumed-session-children-union.sh`.
