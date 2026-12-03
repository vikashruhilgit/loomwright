<!-- bump: patch -->
The setup-memory and meta-sync module-split tests check the split commit, not this checkout
`test-setup-memory-modules.sh` and `test-meta-sync-modules.sh` compared this checkout with the last single-file
script, so every later deliberate edit (F058's valid-branch help line, the cpl-guard lines, #1021's meta-sync
header) failed them on every full clone while CI's shallow clone skipped them. Like `test-automate-trail-modules.sh`
already does, the help/arm equality and the verbatim-move checks now run on the split commit's own tree (a named
SKIP when it is not in the clone), each with a mutation control, and this checkout keeps only durable checks
(`--help` == `-h`, exit 0, empty stderr). The hand-kept `fixtures/meta-sync-since-split.patch` is gone: nothing
has to be updated when meta-sync changes.
