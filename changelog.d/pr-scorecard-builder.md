<!-- bump: minor -->
PR scorecard builder — one hand-run card per Loomwright-opened PR, edited in place
New `scripts/pr-scorecard.sh build|post <pr_url>`. `build` is read-only and prints one card: the
`<!-- loomwright:pr-scorecard -->` marker, a one-line header labelled internal, advisory and not a merge
decision, one row each for the recorded merge-gate outcome line (attributed to the PR by its URL, always
marked head unpinned), the risk classifier's output, the rubric, `/verify` (always unavailable — no verify
source is attributable to a PR head), review rounds and tokens, and a `PR_SCORECARD` `schema_version: 1`
JSON block built only with `jq`. A missing signal shows its named status, never 0 or pass. `post` edits the
oldest comment the current `gh` identity wrote with that marker, or creates one; it never edits another
author's comment, deletes nothing, never edits or merges the PR, and is fail-SAFE (one stderr line, exit 0).
`.supervisor/config.json` `pr_scorecard_post: false` turns posting off. Nothing calls `post` automatically.
Recorded values render Markdown/HTML-inert; a backslash becomes `&#92;`, so it cannot escape a character and undo another step.
Contract: `docs/result-schemas/pr-scorecard.md`.
