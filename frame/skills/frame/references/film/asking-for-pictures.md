# Asking for a picture

Attach the picture that sets the frame first, then one picture for each other job. Say what each one is for. Keep people, objects and style in separate pictures.

- **Crop each picture to only what you trust it for.** Anything else in it can be copied too: a good face in a bad room brings the room.
- **When words miss a detail twice, stop rewording.** Attach a clean cut-out picture of that object, alone on a plain background, and say it is for the shape only.

## A new picture
Four to six sentences, in the same order every time: who or what, the details that matter, the look sentence from `look.md`, light, colour, framing.

## A change to an approved picture
```text
[The change, first.] [Where it is, by pointing at the picture.] [One sentence naming what stays.]
```
Change one thing at a time, in about 60 to 100 words. **Start every edit from the approved picture, never from the last edit.** Each edit changes a little of everything, and the changes add up.

**To add something,** draw it in grey at its planned place, attach that, and ask only for the grey shape to become real. The place then comes from the plan. (Not yet tried on a real generator.)
```bash
frame tool mark_plan ROOM.json APPROVED.png OUT.png PART
```

## Avoid
- Listing what you don't want. Naming a thing invites it, so describe what is there instead: "a bare wall", not "no pictures on the wall". A count, such as "two armrests", is fine.
- Sizes or distances in words. Draw them.
- Pasting the whole description into an edit. Objects get doubled or swapped.
- Two changes at once.

## To change only the light
An edit that asks for new light often redraws the details too. Keep the approved picture (the parent) and take only the light from the edit (the donor). Both must be the same size, with everything in the same place.
```python
import cv2, numpy as np
parent, donor = (cv2.imread(f).astype(np.float32) + 1 for f in ("parent.png", "donor.png"))
soft = lambda p: cv2.GaussianBlur(p, (0, 0), parent.shape[1] / 40)
cv2.imwrite("relit.png", np.clip(parent * soft(donor) / soft(parent) - 1, 0, 255).astype(np.uint8))
```
A sharp new shadow is blurred away, and something the donor moved leaves a glow. Look at the edges of people and lamps.

## Then check
**Look at every object in each new picture, not only the part that changed.** List what the approved picture holds, then tick off each thing: there, same number, same shape, same place. Edits often change something nobody asked about. `shots.md` has the rest.

Enlarge hands, faces and points of contact. Ask a fresh viewer exact questions, such as "how many armrests are there, and what is each one joined to?", never "does this look right?"
