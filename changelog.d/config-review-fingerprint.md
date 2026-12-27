<!-- bump: minor -->
See what changed in the setup before approving it, with one fingerprint of it
`config-integrity.sh review --json` prints one document with everything `approve` would record differently: each new,
changed or removed plugin, marketplace, MCP server, settings hook and instruction file, its added and removed lines,
where a line may hold a key or a password, and why an item cannot be approved. Its `review_id` is one fingerprint of the
whole reviewed setup, so a later approval can tell whether anything moved since the owner read it. The command only
reads: it approves nothing and writes nothing. Inside a session it prints names and counts, no lines and no fingerprint.
`check`, `approve` and `diff` behave as before. The contract is `docs/result-schemas/config-integrity.md` §"The review
document".
