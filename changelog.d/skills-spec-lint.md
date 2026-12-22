<!-- bump: patch -->
The skill frontmatter suite now checks description, name shape, required keys and size against one spec file
`loomwright/scripts/test-skill-frontmatter.sh` checked only that a skill's frontmatter leads the file and that its
`name` equals its directory, so a missing, over-long or block-scalar `description`, a malformed `name`, or a missing
`version` (which `scripts/check-skills-index-sync.sh` skips) passed every gate. It now also reports each of those as a
`VIOLATION`, plus a `lastUpdated` that is missing or empty, and prints an `ADVISORY` line (never a failure) for a
SKILL.md over the line budget, naming the hard size gate that applies. Every limit lives in the new
`loomwright/docs/skills-spec.json`, which cites its sources (the Agent Skills specification and the Claude Code skills
docs, read 2026-11-09); the suite fails closed with `skills-spec unreadable` when that file is missing, malformed or
incomplete. Fixture mutants prove each rule goes red. The `rules` skill's description, the one over the length limit,
is shortened (rules skill 1.4.2) with every dropped detail already stated in its body, and single-quoted:
as a plain value its `: ` made the frontmatter invalid YAML, which the suite now reports too.
