# For other programs

Run these from the folder that holds `frame-work/` and `stories/`, or name it in `FRAME_PROJECT`. Everything Frame keeps for a project stays in that folder, and it lists only that folder. The same name can be used again in another one. While an AI is being asked, copies of the prompt and pictures are in a temporary folder, deleted afterwards.

`status` and `show` change nothing in a project. Each prints one object with a `format` number, now 1, which goes up when a change could break a reader. New fields can appear without that. Paths are relative to the folder.

If something unexpected goes wrong, `status`, `show`, `brief`, `approve`, `finish` and `film approve` with `--json` still print one object, with `ok` false and the reason as `error`, and exit code 1.

## `frame status --json`
Every picture, clip, GIF and film. It's quick, so it can be asked often. Exit code 0 even if a project is broken.

| Field | Meaning |
|---|---|
| `name`, `type` | `photo`, `gif`, `clip` or `film`. `null` if it's too broken to tell |
| `who` | Who acts next: `working` (the AI), `waiting` (the person), `done`, or `broken` |
| `step`, `do` | Where it is, and a fixed word for what happens next, listed below |
| `picture`, `picture_sha` | A picture to show for it, full size, and its `sha`, or `null`. If the file doesn't match the `sha`, it was swapped or edited: don't show it. A film's `sha` is of the file as it is now |
| `clip`, `clip_sha` | The moving one to show for it, in the same way: for a GIF or clip the approved version, or the closest, or the newest. For a film, the clip, rough cut or film its open step is about. `null` if there is none |
| `finished` | The finished file, as `file`, `sha` and `current`, or `null`. `current` is false if something has changed since it was made |
| `changed` | When its own files last changed, in UTC |
| `not_checked` | Slow checks that weren't run, because something changed since the last time. Until they are, `who` is `working` |
| `error` | Only when it's broken |

| Type | `step` | `do` |
|---|---|---|
| Picture, GIF, clip | `still`, `move` | `list` write the list, `agree`, `prompt`, `make`, `view` a fresh viewer looks, `choose`, `finish`, `done` |
| Film | `brief`, `story`, `script`, `roughcut`, `look`, `cast`, `pictures`, `clips`, `edit`, `release` | `write`, `rough_cut`, `route`, `replan`, `staging`, `reality`, `checks`, `make`, `approve`, `edit`, `facts`, `check` run the slow checks, `done` |

The person acts on `agree`, `make`, `choose` and `approve`.

## `frame show NAME --json`
The same fields for one project, and everything else about it. Add `--type request` or `--type film` if the name is both. A film's slow checks are run, which can take a minute, and their answers aren't kept. `frame film next NAME` runs them and keeps the answers, so `status` knows them too. Add `--quick` to skip them as `status` does.

| A picture, GIF or clip | |
|---|---|
| `words`, `request`, `list`, `assumed`, `agreed`, `faults` | The person's words, the settings, the list with its line ids, what the AI chose, their yes, and what the list still lacks |
| `stages` | Each `open`, `approved` or `later` |
| `versions` | `file`, `sha`, `stage`, `maker`, `unchanged`, `rejected`, `waiting_for_viewer`, the viewer's `answers` and `extra`, `measured` faults, and what a fix came from |
| `best`, `approvals` | The closest version, and each yes with the faults they accepted |

| A film | |
|---|---|
| `film` | Title, kind, style, seconds, format, and the `quality` its clips are made in, or `null` |
| `steps`, `missing`, `notes` | The ten steps, what the open one still needs, and what is worth a look |
| `asks` | The shot and file the open step is about, with its `sha` |
| `rough_cut` | The rough cut as it is now, as `file`, `sha` and `current`, or `null`. `current` is false if the script or a drawing is newer, and nobody approved it with these very files |
| `shots` | Each picture and clip: `approved`, `why_not`, what the checks `found`, what they were `unsure` of, and every try |
| `approvals` | Each yes with its files |

## `frame brief NAME --json`
What to give a fresh viewer: an AI that hasn't seen this work. Frame stops with an `error` if nothing is waiting to be looked at.

| Field | Meaning |
|---|---|
| `ok`, `name`, `step` | `step` is the same as in `status` |
| `text` | The words to give it. Add nothing. Attach each `view`, in the order of `versions` |
| `versions` | Each picture waiting: `id`, and the `file` and `sha` it was added with |
| `view` | The picture to attach. It's the file itself if that is a PNG, JPEG or WebP of at most 2000 pixels along its longest side and 3.5 MB. If not, it's a copy that is. For a clip it's its moments in one picture, and `moments` is true |
| `width`, `height`, `view_width`, `view_height`, `scale` | The size before and after. For a clip, both are of the picture of its moments, not of the clip. `scale` is 1 if nothing was made smaller. If it was, `text` tells the viewer so, and to say "unsure" about what is too small to see |
| `boxes` | Parts that were replaced, in the pixels of `view` |

Save its JSON answer to a file, and keep it with `frame judge NAME ANSWER.json`. Copies stay beside the versions. They aren't versions, and are never approved.

## Approving what was seen
Add `--sha` to `frame approve` or `frame film approve`, with the `sha` of the file the person was shown. If the file is another one by now, nothing is approved. For a film's step, it's the `sha` under `asks`.

Add `--json` too, and a refusal prints `ok` false and the reason as `error`, with exit code 1. `frame film approve --json` also prints an object when it worked, with `ok`, `name` and `thing`, the step or the file as `show` lists it under `approvals`. `frame approve --json` then prints a line of text, with exit code 0. A command with a part left out, such as `--words`, prints how to use it and no object, with exit code 2.

## `frame finish NAME --json`
Exit code 0 and `ok` true if the file was saved, with `name`, `file`, `sha` and `warnings`. A warning, such as a join that may show, is for a person to look at: the file is there. If nothing was saved, `ok` is false, with `error` and exit code 1. Without `--json`, the exit code is also 1 for a GIF that is saved but may jump.

Asking an AI for pictures: `sending.md`.
