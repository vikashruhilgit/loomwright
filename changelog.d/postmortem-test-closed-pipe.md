<!-- bump: patch -->
The postmortem append test no longer fails by chance on a busy machine
`test-pr-postmortem-append.sh` piped its input into a script that can exit before reading it. When the writer ran a
moment late, its closed pipe (exit 1 or 141) became the case's exit code and the suite went red. The input is now a
here-string, so only the script's own exit code is checked.
