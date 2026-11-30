<!-- bump: patch -->
The dead Orca status-mirror adapter is removed, and its core-cleanliness guard lives on in its own suite
`loomwright/scripts/adapters/orca/orca-mirror.sh` had no caller, and its status write used `orca --workspace-status
<state>`, which is not an Orca CLI form (Orca 1.4.277 prints its top-level usage and exits 0), so it never set a
status. The owner chose removal on 2026-11-30 (issue #1001): the loomwright-orca Runs panel polls the status JSON
instead. `orca-mirror.sh` and `test-orca-mirror.sh` are deleted. The one guard that suite carried for the rest of
the plugin, legs L and L2 (no non-doc file under `loomwright/` outside `adapters/` names orca, enumerated as git
sees it so a gitignored hit is not reported while a tracked or untracked one is), moves verbatim into the new
`loomwright/scripts/adapters/orca/test-adapter-core-cleanliness.sh`, which the `adapters/*/test-*.sh` glob already
runs. A new mutation-control leg L3 plants a non-doc file naming orca outside `adapters/` on a fixture repo and
asserts the guard's verdict turns FAIL. `ARCHITECTURE_CONTRACTS.md` §"Portability" records the removal, keeps the
probe-once contract as a stated convention, and names the new suite as the guard's home; comments in
`adapters/pr-claim.sh`, `providers/lens-run.sh` and `providers/test-lens-run.sh` no longer cite the deleted files.
