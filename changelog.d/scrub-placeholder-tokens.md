<!-- bump: patch -->
The meta-sync scrub no longer refuses placeholder keys such as sk-AAAA…1234
A token-rule match holding a run of eight or more of one character (`sk-AAAAAAAAAAAAAAAAAAAAAAAA1234`,
`ghp_xxxx…`, `AKIAXXXX…`) is now a placeholder, not a scrub hit. Run automate-2026-12-17-202218, lane L8
(2026-12-21): its merged PR changed the telemetry privacy patterns, and its job record quoted the test
fixture's bait key `sk-AAAA…1234` as an edit anchor. Close-out's push to the meta branch was refused with
`token_sk` and the lane could not close out. An issued key is random, so eight of one symbol in a row practically never
occurs in one (one in 10^11 or rarer per position); any other token match in the same file still hits. The fleet close-out's existing re-scan
(`_fc_mpf_clean`) now reads that record clean and retries the push on its own.
