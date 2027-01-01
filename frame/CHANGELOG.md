# Changelog

Frame releases on its own: each release bumps `frame/.claude-plugin/plugin.json`, its entry in `.claude-plugin/marketplace.json` and this file together.

## 0.8.1 — 2027-01-02

- `frame film approve --json` names the file as the approval does, such as `assets/x.png`, however it was typed.

## 0.8.0 — 2027-01-01

For other programs. Nothing they read before has changed.
- `frame film approve --json` gives the reason when it refuses, and says so when it worked.
- `frame status --json` and `show` name the clip to show, in `clip` and `clip_sha`, before the finished file exists.
- `frame finish --json` says that the file was saved, with what is worth a look under `warnings`. A GIF whose join may show no longer looks like a failure there.
- `frame show` always names a film's rough cut, with its `sha` and whether it's out of date.

## 0.7.1 — 2027-01-01

- The room check no longer gives a size for a small thing, or for one painted far from its plan. It could take the lines of whatever stood beside it, or a pattern on it, and give a wrong size. What counts as a MISS hasn't changed, and it now says to look by eye.

## 0.7.0 — 2027-01-01

- A picture too large for an AI to open no longer gets stuck. The fresh viewer gets a smaller copy, and is told so. The approved file stays the original.
- `frame brief NAME --json` gives other programs the viewer's words and each picture to attach.

## 0.6.0 — 2027-01-01

- A film keeps one quality for all its clips: `frame film quality NAME 720p`, then `frame send … --film NAME`. One clip can still have its own.
- `frame status --json` names the finished file, and gives the `sha` of it and of the picture to show.
- `frame makers --json` says what quality there is for each job. Grok has none to choose for pictures, and asking for one is refused instead of ignored.

## 0.5.0 — 2027-01-01

Other programs can read what Frame knows.

- `frame status --json` and `frame show NAME --json`. How to read them: `skills/frame/references/for-programs.md`.
- `frame status` lists films too, and one broken project no longer stops the rest.
- `FRAME_PROJECT` names the folder for requests too, not only for films.
- `--sha` on both `approve` commands refuses a file that isn't the one the person saw.

## 0.4.0 — 2027-01-01

New: Frame can ask an AI for the pictures and clips itself. Every time needs the person's yes. Grok's command-line tool is the first, and any other AI still works by hand.

- `frame makers` lists the AIs, what each can do, and whether it's ready.
- `frame make NAME --maker grok --count 3` makes the open step of a request, and each version remembers who made it. `frame send` makes one loose file.
- A maker runs with an empty home folder, so the person's own instructions, skills, plugins and settings can't go along. Nothing is sent unless the maker shows that it sees none.
- Attached pictures go under plain names, without the place and date a photo can carry.
- `--json` gives other programs a clear answer, including whether anything left the computer.
- New pictures have worked on the real Grok, six out of six. Clips, and changing a picture, have only been tried on a stand-in.

## 0.3.1 — 2027-01-01

The film guides hold more of what was learned by making real pictures: cropping references, when to attach a cut-out object, changing only the light, and how to check hands, cords, faces and every object in a new picture.

## 0.3.0 — 2027-01-01

In a film, two checks can't be skipped any more.

- A picture or clip can't be kept or approved until its reality sheet passes. Each file has its own sheet: `frame tool reality new NAME FILE`.
- Nobody is asked to approve a picture until `frame film check NAME FILE` has run on that exact file. Changing the file or its plan voids the result.
- A fault the checks found needs a yes from someone who was told about it (`--even-so`). A picture of another place can't be approved at all.

Fixed:
- `picture_check` could print MISS for a hip height and still pass.
- Stopping halfway through recording a rejection left the old approval standing.
- A mistake in `project.json` is named instead of crashing.
- `--kind` has to fit the file's name.
- `frame tool` says when a tool doesn't exist.
- The rough cut no longer leaves ffmpeg waiting when a frame fails, and accepts an episode's length.

## 0.2.0 — 2027-01-01

Whole films: `frame film` takes a story through ten approved steps, from the idea to the finished film, and `frame tool` holds the tools it uses: planning a place in real sizes, grey layouts, a reality check, a timed rough cut with voices, checks on pictures, clips, lips and places, and the final edit.

## 0.1.0 — 2027-01-01

First version: photos, short clips and GIFs, from a plain request to an approved result. Full films aren't in it yet.
