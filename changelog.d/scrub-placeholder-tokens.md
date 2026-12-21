<!-- bump: patch -->
The meta-sync scrub no longer refuses placeholder keys such as sk-AAAA…1234
A token-rule match whose body, the text right after its prefix, starts with eight of one character (`sk-AAAAAAAAAAAAAAAAAAAAAAAA1234`,
`ghp_xxxx…`, `AKIAXXXX…`) is now a placeholder, not a scrub hit. Run automate-2026-12-17-202218, lane L8
(2026-12-21): its merged PR changed the telemetry privacy patterns, and its job record quoted the test
fixture's bait key `sk-AAAA…1234` as an edit anchor. Close-out's push to the meta branch was refused with
`token_sk` and the lane could not close out. An issued key is random, so a body that starts with eight of one symbol practically never
occurs (one in 10^11 or rarer). A run later in the match never clears it, so text glued onto a real key cannot
hide the key, and any other token match in the same file still hits. The fleet close-out's existing re-scan
(`_fc_mpf_clean`) now reads that record clean and retries the push on its own.
