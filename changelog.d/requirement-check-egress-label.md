<!-- bump: patch -->
The capabilities list says that the requirement check sends data off the machine
`capabilities.json` listed `requirement-check.sh` only as a script that changes user settings. It also sends the requirement's text to the model, so its approval reasons now include `egress`, like the other scripts that call `claude -p`. The calls that need no approval are unchanged.
