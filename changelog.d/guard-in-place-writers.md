<!-- bump: patch -->
The test-integrity guard denies git apply, patch and other in-place writers of protected files
In an armed session the guard's Bash matcher now denies `git apply`, `git am` and `patch` when an argument or the
patch's own header paths name a protected file, and denies them outright when it cannot read the patch (stdin, `-`,
a `<` redirect, a process substitution, a missing path, `git am --continue`). It also denies `git checkout`/`git
restore` of a protected pathspec, `perl -i`, `dd of=`, an `rsync` destination and an interpreter one-liner whose
code string names a protected path. The same verbs on other paths, and the read-only forms (`git apply --check`,
`patch --dry-run`, `git am --abort`), stay allowed. Before this, `git apply p.patch` rewrote `hooks.json` with the
guard allowing it (issue #1023). `docs/HOOKS.md` now says the opt-out is read only from the environment the session
was launched with, so a `LOOMWRIGHT_ALLOW_GATE_CONFIG_EDITS=1 <cmd>` prefix has no effect, and lists what the matcher
still cannot see.
