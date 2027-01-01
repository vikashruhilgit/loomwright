# Frame

Say what you want in normal words, and Frame helps you get there: a photo, a short clip or a looping GIF.

```text
/frame:make a red mug on a wooden table in morning light
```

| Command | What it does |
|---|---|
| `/frame:make` | Starts from your words |
| `/frame:next` | Carries on from where it stopped |
| `/frame:fix` | Changes one thing and leaves the rest alone |
| `/frame:check` | Checks a picture, clip or GIF you already have |
| `/frame:status` | Shows everything in progress |
| `/frame:setup` | Checks your computer |

## How it gets to what you want
1. It writes your request as a short list, and you correct it.
2. It prepares the prompt for the picture tool you use.
3. Someone who hasn't seen the work compares each version with the list.
4. You see the versions side by side, with what is right and what is missing.
5. It fixes one thing at a time. Everything outside the fix stays exactly as it was.
6. For a clip or GIF, the still is approved first, and then it moves.

After two failed fixes of the same thing, it changes the plan instead of trying the same words again.

## What it needs
Python 3.9 or newer, `numpy`, `opencv-python` and `ffmpeg`. Comparing faces within a clip also needs a Mac with Apple's developer tools. You also need a picture or video tool of your own, because Frame doesn't make the pictures.

Any other AI can use it too: start with `skills/frame/SKILL.md` and run `bin/frame`.

## What it can't do
It can't promise a perfect first try, tell whether a picture is good, or be sure about fingers and natural movement. You make the last check. Full films aren't in it yet.
