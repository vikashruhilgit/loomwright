<!-- bump: patch -->
A lane is told who really answered its question
Every answer but a policy's reached a lane as "answered by the owner", also one the Manager gave. `lane-answer` and `phase-answer` now take `--answered-by <who>` for every question, and the lane is told that name. With no name it is told that who answered was not recorded, and the scope line in the run file names no one. Only `--answered-by owner` counts as the owner's, so the question about leaving automatic resuming off is refused without it. A program that answers for the owner, such as Loomwright Studio, should pass it.
