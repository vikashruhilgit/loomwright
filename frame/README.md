# Frame

Say what you want in normal words, and Frame helps you get there: a photo, a short clip, a looping GIF or a whole film.

## Install
Inside Claude Code:

```text
/plugin marketplace add vikashruhilgit/loomwright
/plugin install frame@atelier
```

It works on its own, without Loomwright. Then try:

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

## Whole films
Ask `/frame:make` for a trailer, short, episode or advert. Frame takes you through ten steps, from the idea to the finished film. You approve each one, and nothing is generated until the story works as a timed rough cut in grey drawings. Nobody asks you to approve a picture before it has been checked, and nothing is kept until someone fresh agrees it could really happen. Places are planned in real sizes, so rooms and people stay the same from shot to shot.

## What it needs
Python 3.9 or newer, `numpy`, `opencv-python` and `ffmpeg`. Films also need `Pillow`, and a Mac for the rough cut's voices, the lip check and the people check. Comparing faces within a clip also needs a Mac with Apple's developer tools. You also need a picture or video tool of your own, because Frame doesn't make the pictures.

Frame works with any picture or video AI. For most, it gives you the words and the pictures to attach, and you bring the files back. If you have Grok's command-line tool and are signed in, Frame can ask it for you, with your yes each time. It makes sure only the prompt and the pictures you agreed to are shared, and not your own instructions, skills or settings. How, and how to add another AI: `skills/frame/references/sending.md`.

Any other AI can use it too: start with `skills/frame/SKILL.md` and run `bin/frame`. Another program can read everything as JSON: `skills/frame/references/for-programs.md`.

## What it can't do
It can't promise a perfect first try, tell whether a picture is good, or be sure about fingers and natural movement. You make the last check.
