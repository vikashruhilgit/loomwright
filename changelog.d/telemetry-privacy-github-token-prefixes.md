<!-- bump: patch -->
Telemetry's privacy gate blocks every GitHub token kind, not just classic PATs
The core's privacy deny-list and the wrapper's stderr redactor matched only `ghp_`, so a GitHub OAuth (`gho_`),
user-to-server (`ghu_`), App installation (`ghs_`) or refresh (`ghr_`) token, or a fine-grained PAT (`github_pat_`),
passed the fail-CLOSED scan and reached `telemetry.log` unredacted. The `github-token` row is now
`gh[pousr]_[A-Za-z0-9]{20,}` (classic `ghp_` behaviour unchanged) and a new `github-pat` row,
`github_pat_[A-Za-z0-9_]{20,}`, follows it in both `send-telemetry-core.sh` and `send-telemetry.sh`; either match
exits 2 with `PRIVACY_BLOCKED pattern=github-token|github-pat`, and the wrapper logs `[REDACTED:github-token]` /
`[REDACTED:github-pat]`. The two inline copies are now pinned together: a parity case in
`test-send-telemetry-core.sh` fails when the wrapper's regex set differs from the core's minus the body-only
`env-assignment` row. `test-send-telemetry-core.sh` gains a per-prefix true-positive case for each new prefix and
the near-misses `ghs_short`, `ghx_…` and `github_pat_short`; `test-telemetry.sh` gains five `secrets-bait-*`
fixtures and its first test of the wrapper's redactor. `docs/TELEMETRY.md`, the telemetry skill and the plugin
README now name the whole token family.
