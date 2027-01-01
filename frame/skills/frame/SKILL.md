---
name: frame
description: Make a picture, photo, short clip, animation or GIF that matches what the person asked for, or fix or check one they already have. Use when someone asks for an image, photo, drawing, video clip, animation or looping GIF, says a generated picture or clip is wrong, wants one thing changed without changing the rest, wants a clip turned into a GIF, or wants a whole film, trailer, short or advert with a story, voices and several shots.
version: "0.4.0"
lastUpdated: "2027-01-01"
---

# Frame

The first result is often wrong. Frame is the way from there to what the person wanted: write down what they asked for, compare every version with it, and change one thing at a time.

`frame` below means `"${CLAUDE_PLUGIN_ROOT}/bin/frame"`. If that variable is empty, it is `bin/frame` two folders above this file. Run it from the person's project folder. Work is kept in `frame-work/NAME/`.

## Start
1. Run `frame doctor` the first time.
2. Run `frame new NAME photo|gif|clip --words "their exact words"`.
3. Run `frame next NAME`, do the one thing it says, and repeat until it says DONE.

`ASK THE PERSON` means stop and ask. Pass on their exact words: a question, or "yes, but…", isn't a yes. Never answer for them, and never write their yes yourself.

## A whole film
A story, voices or several shots: read `references/film/start.md` and follow it instead of the steps above. The rules below still hold.

## Rules
1. **Ask before anything is sent, uploaded, bought or downloaded,** and say how many versions. Frame sends nothing itself, except `frame make` and `frame send`, and those need their yes each time.
2. **Use the tool they already have.** `references/sending.md` shows which AIs can be asked from here. If you can't reach it, give them the prompt and the pictures to attach, and ask for the files back.
3. **Whoever made it doesn't judge it.** Give the text from `frame brief` to a new agent that hasn't seen this work, add nothing to it, and save the answer exactly as it comes back. Frame can't tell an invented answer from a real one. If you can't start one, ask the person to look.
4. **"Unsure" and "LOOK" aren't passes.** Tell the person in plain words.
5. **Always fix from the best version,** never from a fix of a fix that went wrong.
6. **After two failed fixes of the same thing, change the plan:** another angle, a simpler scene, a reference picture or another tool.
7. **Promise a process, not a perfect first try.**

## Turning their words into the list
Fill in `frame-work/NAME/request.json`:

| Field | What goes in |
|---|---|
| `must` | 2 to 12 things that have to be there. One fact each, which someone could check by looking: "The mug is red", not "a nice mug" |
| `never` | Only what they said they don't want, or what would ruin it. Say the thing itself: "Writing or letters" |
| `moves` | For a clip or GIF: 1 to 3 movements, and how they end |
| `shape`, `use`, `style` | Such as `16:9`, "phone wallpaper", "photo" |
| `assumed` | Everything you chose yourself, so they can correct it |
| `camera` | `still`, or `moves` if they asked for it |
| `seconds`, `width`, `limit_mb` | Length, and for a GIF its width and largest size |

Ask at most three questions, and only if the answer changes the picture. Choose the rest and list it under `assumed`. If they give a reference picture, say what it is for: the person, the place or the style.

## Writing the prompt
Read `references/asking.md` first. Then run `frame prompt NAME`.

## Fixing one thing
Edit the best version, asking only for that change. Then run `frame fix NAME v2 EDITED --for m3 --box left,top,width,height`. `m3` is the third line under `must`, `n1` the first under `never`, and for anything else use a few words. The box is in pixels of that picture. Only the box is taken from the edit, and everything outside it stays exactly the same. Make the box big enough to hold the whole change, with its shadow. Then it goes back to a fresh viewer.

If the change touches the whole picture, such as the light or the style, it isn't a fix. Make new versions.

## Something they already have
- What changed between two pictures: `frame same OLD NEW`
- Faults in a clip: `frame clip FILE`. Add `--still PICTURE` if it was made from one.
- A loop or GIF: `frame loop CLIP OUT.gif --least 1 --most 4`

## Limits to tell them
Frame can't see whether a picture is good, count fingers, or tell if movement is natural. Fresh viewers miss things too, so the person makes the last check. Faces are only compared within one clip, and only on a Mac. A film's rough-cut voices, lip check and people check also need a Mac.
