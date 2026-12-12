<!-- bump: patch -->
An interactive /review-pr --until-mergeable drain starts instead of refusing claim_holder_not_in_session
The drain refused at round 0 whenever the session's env carried no `LOOMWRIGHT_CLAIM_HOLDER`, which is every
interactive session Loomwright did not launch. The variable only matters to the optional claim-guard hook, which
reads it to admit the session's own pushes. A new adapter query, `pr-claim.sh guard`, reports whether a claim-guard
watches the session: an Orca terminal, or a Claude Code settings file that names the guard marker; an unreadable
file counts as watched. With no holder and no guard, the driver now generates a per-run holder
(`loomwright@<host>/review-<pr#>-<hex>`, as the detached dispatch does), takes the claim and drains. The fix worker's
pre-push assert names that holder with `--holder`. With a guard watching, the refusal stays and names where the
guard is installed.
