<!-- bump: minor -->
The auto-merge gate uses the configured base branch, not a literal main
`gate-eval` condition 2 no longer requires the PR's live `baseRefName` to be the literal `main`. After the head
checks it resolves the base once, through the sibling `resolve-base-branch.sh --repo <checkout>`, and requires the
live base to equal it, so `--auto-merge` can fire on a repo whose base is, for example, `development`. A PR into any
other base parks `base_branch_mismatch`, and a base that cannot be resolved parks `base_branch_unresolved`, with no
`main` fallback; both now park in condition 2, before condition 3 is read. Condition 6 reuses the value condition 2
resolved as its `origin/<base>` diff base instead of calling the resolver a second time, so the two conditions can
never disagree. The literal-`main` base check and its park reason are retired; a repo whose base is `main` behaves
as before. Three golden `gate-eval` fixtures gain a `setup` that names `origin/HEAD`, because the resolver now runs
before their later-condition park.
