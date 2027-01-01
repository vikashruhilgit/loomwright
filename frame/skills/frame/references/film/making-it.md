# From idea to finished film

Ten steps. `frame film next NAME` always says which one you're on. Each step ends with the person's approval, because a change costs more the later it comes. Nothing goes to a generator before step 5.

## 1. Brief
One page: who it's for, what they should feel, and the one picture they must remember. Every later choice is judged against it. Ask the person; don't guess.

## 2. Story facts
Ages, heights, sizes in cm, how each object works, where people sit, where light comes from. Anything left blank here, the generator will make up, differently each time.

## 3. Script
- **One shot, one action you can see.** The video models tested got a sequence of actions right less than 30% of the time, so the plot has to come from the cuts.
- Cut around what generators do badly: things touching, breaking or pouring, fine finger work, two people handling one object. Show just before, then just after, and let the sound carry the moment.
- Ordinary talk runs at about 3 words a second.
- Keep each shot under 15 s. Most work best at 3 to 6 s (our judgment, not measured).
- **Trailer:** one promise, rising stakes, no ending. About 2 minutes is usual. **Short:** one change in one person. **Episode:** a hook in the first scene, and a reason to come back at the end. (Craft advice, not measured.)

## 4. Rough cut
The whole film in grey drawings with timed voices. It costs no generations, and it shows a dull or confusing film while that's still cheap to fix. Draw planned places with `frame tool stage` (see `shots.md`). Shots with no drawing show a card.

## 5. Look
Read your column in `styles.md`. Write one sentence that goes word for word into every new picture. Make two or three pictures that set the look, one for each main kind of light, and get them approved.

## 6. People, places and objects
- **People:** separate pictures for each view you need, such as close, waist up, full figure and from behind, on a plain background in even light.
- **Places:** an approved empty picture of each place first. People are then put into it, so the generator doesn't invent the room again for every shot. This is the step most likely to stop rooms changing.
- **Objects:** one picture for each state, such as whole and broken.
- Try each reference in two or three trial pictures before you rely on it.

## 7. Pictures, every one before any clip
For each shot:
1. **Route.** Does it have contact, breakage, two actions, fine hands or an exact size? Two or more: simplify it, cut around it, or use a still or layers.
2. **Layout.** Draw it from the plan. If one thing is being added, draw that thing in grey onto the approved picture with `frame tool mark_plan`.
3. **Ask** as `asking-for-pictures.md` says.
4. **Choose** from two to four versions: free checks first, then whether it shows what was asked, then beauty. Reject all of them if all have a fault.
5. **Put back what should not have changed.** After an edit, copy only the wanted area onto the approved picture.
6. **Check closely:** run `frame film check NAME FILE`, then look at every object, hands, faces, eyes, writing, and every place where two things touch.

Fix a fault here. A clip only copies it.

## 8. Clips
Start from the approved picture. Add an approved end picture when the final pose matters and the generator allows one. Describe the movement only, as `asking-for-clips.md` says. Expect about four tries for each one you keep (one seller's count, not a rule). Then run `frame tool film clip`, and `frame tool lip_check` when somebody talks.

## 9. Edit, sound and colour
Write `edit.json`; `frame tool film -h` shows how. Then `frame film cut NAME` joins, mixes, sets the loudness and exports.

- **Cut** for story and feeling first, then where people look, then matching movement. Keep only the good seconds of a clip.
- **Sound in layers:** voices, room sound, footsteps and touches, single effects, music. Silence with no room sound feels broken. Let some sounds start before their picture.
- **Colour:** run `frame tool film match`, bring each shot to its scene, then add light grain to everything last. Grain hides small differences. It can't fix wrong light.
- **Watch it four times:** story, picture, sound alone, and once on a phone.

## 10. Release
Labels and rights. YouTube wants realistic AI scenes disclosed, and exempts clearly unrealistic animation. Instagram's and TikTok's pages couldn't be read, so check them. Read the generator's live terms before you sell anything: some limit commercial use or ask for credit.

## What this can't do
It catches many faults early and stops a step being skipped. It can't tell a good story from a dull one, count fingers reliably, or prove that a clip obeys physics. The person decides what's good.
