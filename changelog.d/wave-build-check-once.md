<!-- bump: minor -->
A wave build checks its head once: GitHub's required checks when the base has them, not the full local suite as well
New per-repo profile key `ci_gate` (`auto` | `local` | `affected`, default `auto`), read through the new
`automation-profile.sh ci-gate <root> [--base <b>]` (one `ci_gate github|local|affected — <why>` line).
`wave-build` step 7 now runs ONE gate for the merged head: under `auto` with a base that requires status
checks it runs only the cheap checks, new `scripts/ci-local.sh --early` (the static gates and the
early-marked tests, the loop-inventory and id checks among them), and the wave PR's required checks gate
the full suite. A base with no required checks, an unreadable protection, a non-GitHub origin, no gh, or an
empty or unknown reading runs the full `scripts/ci-local.sh`, as before; `local` always does, and `affected`
runs `--affected`. A project ci-local.sh that refuses the flag gets the full run, said in a line. The
`ci gate —` line, the record's `ci` field and the wave PR body say which gate ran. Live case: run
automate-2026-12-09-005520 ran the full local suite on every wave tree it kept logs for: 15 finished tries
over 6 waves, 35–93 min each, about 14.9 h. GitHub CI then ran the same suite on each wave PR (16–21 min).
That run's early phase took 30–72 s a try. `phase-timing.sh` now reads `ci-local --early` verdicts.
