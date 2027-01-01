# How to work on one shot

Settle what can be measured before spending a generation. A failed step stops the shot.

| Step | Do | Tool | Stop if |
|---|---|---|---|
| 1. Route | Contact, breakage, two actions, fine hands or an exact size? Two or more: simplify it, cut around it or use a still | `frame film plan` | No route fits |
| 2. Math | Write the scene in cm, then check it | `stage check` | Any FAIL |
| 3. Layout | Grey figures in the real room. Look at it with the person | `stage draw` | It doesn't tell the story |
| 4. Prompt | Fill in one pattern from `prompts.md` | | It needs two actions |
| 5. Is it clear? | Is every detail we've already shown in the prompt? Is today's layout attached? Could someone fresh misread it? | `before_send`, `picture_check refs` | Any MISS, or a doubt nobody has answered |
| 6. Reality sheet | Write one for each picture and each clip, and get it reviewed by someone fresh. Without a pass nothing can be kept | `reality` | Not POSSIBLE |
| 7. Make | Two tries at most, then change the staging, not the words | The person's generator | Two failures with the same fault |
| 8. Measure | Run every forced check on the exact file, then the sizes, the colours, and faces and hands enlarged. For talking, the lips | `frame film check`, `stage measure`, `measure_style`, `lip_check` | Another place, a wrong size, or a line over a still mouth |
| 9. Approve | Show the person the picture and the numbers, weak points first | `frame film approve` | The file changed after its checks |

Every tool runs as `frame tool NAME`. Add `-h`, or run it with nothing after it, to see how.

## What can't be skipped
`frame film` holds every picture and clip to this, and `next` says which part is missing:

1. **To keep it:** exactly one reality sheet names the file on its `Makes:` line, and that sheet passes. So save the version you keep under that name.
2. **To ask the person about a picture:** this has run on that exact file.

```bash
frame film check NAME assets/PICTURE.png
```

It runs `picture_check` for writing and hands, for the people if the shot's scene has any, and for the room, then `same_place`. Change the picture or its plan and it has to run again.

| What it says | What happens |
|---|---|
| UNSURE | Tell the person what couldn't be measured |
| MISS, or a check this computer can't run | Make it again, or tell the person. Only if they still say yes, add `--even-so` to `approve` |
| Nobody has compared the place | Get the `same_place` review first. Nothing replaces it |
| NOT THE SAME PLACE | Make it again. Nothing overrides this |

A rejected version needs neither: record it with `take` and say what was wrong.

## The timed rough cut
Before the first clip, play the whole script with grey drawings. It costs no generations. A line that runs past its shot is a MISS. People talk at about 3 words a second. At 2.2, which suits a slow narrator, talk sounds like slow motion. `frame film next` gives the whole command.

## Voices
`film/voices.json`, inside Frame, lists 488 real voices from three free banks, with pitch, pace and sound quality. `donated` has no labels. `vctk` gives age, accent and gender, but its oldest woman is 33, and it needs a credit. `voice-zero` is audiobook readers, with accents partly guessed. Pick a few with numbers, then choose by ear: numbers can't hear age or warmth.

```bash
frame tool voice_bank pick voices --pitch high --pace slow --accent english --page voices.html
```

The page plays each clip from its bank and saves nothing. Only the `donated` speakers agreed out loud to voice cloning. Settle permission before giving anyone's recording to a voice tool.

## Who is speaking?
Run this on every clip with a spoken line. A generator can play a line over a closed mouth.

```bash
frame tool lip_check CLIP.mp4 --lines on,off
```

`--lines` gives the script's lines in order, `on` or `off` screen. A still mouth is a MISS, and a face it can't judge is UNSURE. It can't read lips, so a mouth moving to the wrong words still passes. Its limit comes from seven clips of two painted faces, so check by eye in a new style.

## One plan for each place
Everything built into a place goes once in `previz/places/NAME.json`. A file in `previz/rooms/` is only a camera there. Anything the plan leaves out, lamps included, the generator makes up differently each time.

```bash
frame tool stage place previz/places/NAME.json OUT.png
```

For a painting with a single view, give the room file its own `fixed` list, measure at least six points on the picture at two or more depths, and run `frame tool stage solve`. If no camera fits, the painting's perspective isn't consistent. Say so, and don't force it. Never edit a room to make a shot work.

`picture_check room` also reports planned things it can't find, and long lines on a wall, floor or ceiling that the plan doesn't have. It misses small, soft or curved things. Its limits come from three paintings.

## Before a picture is made
Sends went wrong because of what the generator was told: a layout with blank space, a prompt that never said the seats had two cushions, an edit sent without its layout. So run:

```bash
frame tool before_send check SHEET.md --room previz/rooms/NAME.json --attach A.png B.png
```

It says which brief to run next, `list` or `brief`. Give each one, word for word, to a new agent, and never write its answer yourself. Do this before the reality review, because changing the sheet voids that review. `frame tool reality check` runs it again. A pass means we asked clearly, not that the generator will obey.

## Is it the same place?
Before the person sees a new picture of a place, give this brief to a new agent, then run `frame film check` again. NOT THE SAME PLACE is a MISS. SAME PLACE, WITH DIFFERENCES: show the person the list and let them decide.

```bash
frame tool same_place brief PICTURE.png --room previz/rooms/NAME.json
```

## Looking closely at a finished picture
Do this on every version, before the person sees it.

- **Every object, not only the changed part.** Compare each one with the approved picture.
- **Hands:** measure a hand against the face of the same person. From the heel of the palm to the longest fingertip is about as long as from chin to hairline. A wrong size is a fail: make the picture again. Don't shrink or patch the hand, because the wrist and arm were drawn to fit it.
- **Cords, straps and handles:** follow each one from end to end. It has to start somewhere, go over or under things in a way that's possible, and arrive somewhere. Where it passes behind something, it has to come out in line.
- **Faces:** put both crops side by side at the same scale, and compare only faces turned the same way. A different angle looks like a different person.
- **What changed:** measure two pictures only after decoding both the same way: the same tool, colour setting and size, both from their original files. A JPEG against a PNG, or a screenshot against a file, shows changes that aren't there. `frame same OLD NEW` opens both the same way.

## Your story's own facts
- `previz/canon.json`: real sizes in cm, such as `{"cup": {"w": 8, "h": 6}}`. Optional.
- `previz/style-groups.json`: which approved pictures share a look, for `measure_style`.

## What the math covers
| Checked | Not checked |
|---|---|
| Reach, support and standing room | Whether the numbers you typed are honest |
| Whether a face or a spout can be seen from this camera | Faces, likeness, hands and fingers |
| Sizes against the story and the room | Cloth, water, and how things move over time |
| Hands with nothing to hold | Kneeling, lying or leaning far: figures only stand or sit |

A pass isn't a verdict. The fresh reviewer and the person still decide.
