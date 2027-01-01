---
description: Check a picture, clip or GIF - what changed, what's broken, and what couldn't be checked
argument-hint: "file, or two pictures to compare, or a name"
---

# /frame:check

Check: `$ARGUMENTS`

- **Two pictures:** run `"${CLAUDE_PLUGIN_ROOT}/bin/frame" same OLD NEW`.
- **A clip or GIF:** run `"${CLAUDE_PLUGIN_ROOT}/bin/frame" clip FILE`. Then have a fresh agent look at moments from it for hands, things passing through each other and odd movement.
- **One picture:** have a fresh agent, given only the picture, count hands and fingers, people and objects, read any writing, and list anything that couldn't be real.
- **A name:** follow `frame next NAME`.

Answer in plain words: what is wrong and where, what looks right, and what nobody could check. Change nothing.
