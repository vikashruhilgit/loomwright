---
description: Change one thing in a picture and leave every other pixel alone
argument-hint: "what to change, and the name or file"
---

# /frame:fix

The change: `$ARGUMENTS`

Read `${CLAUDE_PLUGIN_ROOT}/skills/frame/SKILL.md`, "Fixing one thing".

- If the picture belongs to a request in `frame-work/`, fix its best version. If that still is approved already, run `frame reopen NAME still --why "the change"` first.
- If it is any other file, start a `photo` request for it. Under `must`, put the change and the things in the picture that have to stay. Once they agree, add the file as the first version.

Ask before sending anything to an image tool.
