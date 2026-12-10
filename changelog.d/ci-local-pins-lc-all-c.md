<!-- bump: patch -->
`ci-local.sh` runs every gate and self-test under `LC_ALL=C`
Under a UTF-8 caller locale such as `LANG=C.UTF-8`, macOS awk aborted with `towc: multibyte conversion failure` on non-UTF-8 input, and three self-tests failed that pass under `C`. `scripts/ci-local.sh` now exports `LC_ALL=C` before anything runs, and `scripts/test-ci-local.sh` pins that a gate and a test both see it. A self-test run directly, outside `ci-local.sh`, still gets the caller's locale.
