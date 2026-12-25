<!-- bump: patch -->
A lane whose pull request was opened outside its own driver closes by itself once the owner merges it
When a lane's run file names neither a PR nor a branch, `lane-status` and `fleet-closeout` now look for the PR of the
branch checked out in the lane's clone, with the same rule as before: opened at or after the item was picked. Such a
lane used to stay `stalled` after the owner merged its PR, and every item waiting on it stayed blocked. Nothing is
adopted on the base branch, on a detached HEAD, from another branch, or from a PR older than the pick. The check that
the merged PR holds every lane commit now fetches the merged head first when the clone lacks it, so a merge after
GitHub's "Update branch" button closes out instead of being held. A lane commit that is missing from the merged PR
still holds the lane and asks the owner.
