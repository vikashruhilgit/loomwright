<!-- bump: patch -->
Four test suites no longer write into the plugin folder another test is checking
CI failed now and then in `test-supervisor-next-step.sh` (`CI H7`) with a plugin that read as changed right after it was
approved. The writers were the provider suites (`test-lens-run.sh`, `test-lens-compare.sh`, `test-write-run.sh`,
`test-write-run-otel.sh`): each put scratch `provider-teststub*.sh` files into the checkout and removed them at the end,
while `config-integrity.sh` hashed that same folder for another test. They now run from a scratch copy of the scripts
(`plugin-copy-lib.sh`). `run-self-tests.sh` fails a CI run in which anything under the plugin folder was added, removed or
rewritten while a test ran, even when the test cleaned up, and names the paths and the tests that were running; a local
run only reports it (`SELF_TEST_LIVE_TREE`). What `config-integrity.sh` detects is unchanged.
