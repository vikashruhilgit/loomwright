---
description: Make a photo, clip or GIF from plain words - Frame lists what you asked for, prepares the prompt, compares every version with the list and keeps going until you say yes
argument-hint: "what you want, in your own words"
---

# /frame:make

The person wants: `$ARGUMENTS`

If that is empty, ask what they want to make, and stop.

Read `${CLAUDE_PLUGIN_ROOT}/skills/frame/SKILL.md` and follow it from "Start". Choose `photo` for anything that doesn't move, `gif` for a short silent loop, and `clip` for a single moving shot. Give it a short name from their words. If they want a film with several shots or a story, follow `references/film/start.md` in that skill's folder instead.
