<!-- bump: patch -->
Every split test part refuses to run on its own or re-runs its runner for itself, and CI now fails on one that does not
A part under a `loomwright/scripts/test-*.d/` directory is meant to be sourced by its runner, which sets up the
fixture roots and counters its legs use. Run on its own with `bash <part>`, it has none of that and can act on the
caller's checkout (issue #994 deleted a live `/automate` run file). The next-step and setup-memory parts still had no
guard. Each next-step part's first command now re-runs `test-automate-next-step.sh --part <its own name>`, the guard
its later parts already carried, so a pin mutation that names a part stays a real test run. Each setup-memory part's
first command now checks that `test-setup-memory.sh` sourced it and otherwise prints one line naming that runner and
exits 2. The two fixture `cd` groups in `test-setup-memory.d/05-branch-mode-consent.sh` that ran on after a failed
`cd` now open with `cd "${1:?}" || exit 1`, which also stops on an empty operand that macOS `/bin/bash` 3.2's `cd`
accepts. A new early test, `test-split-part-guards.sh`, reads the parts from `git ls-files` and each part's runner
from its directory name, and fails naming any part whose first command is not one of the two accepted guards for its
own runner and its own name, with the argument shape that runner takes. A control leg plants unguarded, misnamed,
late and wrongly-shaped guards in a scratch tree and checks each is named. It runs `test-automate-trail.sh`'s
`cd`-group scan, read from that file and first proven on its planted control lines, over the next-step and
setup-memory parts, and fails closed when the program cannot be read or does not reproduce the control result. It
replays every part on its own from a scratch checkout beside stub runners and checks that a sentinel run file and the
checkout are left untouched. Test-only; no runtime script changed.
