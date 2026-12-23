<!-- bump: minor -->
A killed drain's PR claim frees on the next take, the postmortem session gets a pinned allowlist, and the isolation flags have one definition
**Leftover PR claim.** A drain that was killed (`kill -9` runs no trap), crashed or lost its session kept its PR
claim until the lease ran out, so every other drain or lane on that PR was told `held` for up to an hour.
`pr-claim.sh` now records, on `take` / `renew` / `renew-if-due`, the process the claim lives as long as
(`LOOMWRIGHT_HOLDER_PID`, else the harness session pid) with its start time, in a file of this machine
(`LOOMWRIGHT_CLAIM_LOCAL_DIR`, default `pr-claim-holders` under the machine state dir). A later `take` on the same host
that finds the PR held by a holder whose recorded process is gone, or whose pid now names another process,
deletes that holder's markers and takes the PR (` reclaimed_dead=<holder>` on the `taken` line); a failed delete
answers `held`. A holder with no record here (another machine, a bot) is still judged by its lease alone.
`release`, and a park the on-park hook took over, drop the record. `test-pr-claim.sh` DH0–DH10 reproduce the
leftover claim with a process killed `-9` and pin the fix, with a mutation control. **Postmortem permissions.**
`dispatch-pr-postmortem.sh` now launches the session with `--permission-mode dontAsk`, an `--allowedTools` list
naming exactly what `/loomwright:pr-postmortem` runs and `--disallowedTools WebFetch,WebSearch,Task`, so its tools
no longer depend on the user's settings. A live probe (`fixtures/postmortem-allowlist-probe.json`) showed the
protocol's inline trend append could never pass such a list (the CLI never pre-approves a line carrying a `$`), so
the append moved into a new script, `pr-postmortem-append.sh`, and SKILL Step 5 pipes the gather into it with
literal values; the final run had zero permission denials and wrote its trend line. **One definition of the
isolation flags.** `--setting-sources user --strict-mcp-config` now lives only in `session-isolation-lib.sh`
(`LW_ISOLATION_FLAGS`); the postmortem and review dispatchers both source it and launch nothing when it is
missing or empty (`ISOLATION_UNRESOLVED`, exit 0, no marker).
`test-session-isolation-lib.sh` fails when a launcher writes the flags itself, stops sourcing the library, or
gives `ISOLATION_FLAGS` a value of its own.
