# Prompts to fill in

One pattern for each job. **Geometry carries size and place. Words carry the look and the action.** Grok keeps the first picture's room closely and ignores sizes given in words.

## 1. A start picture from a grey layout (not yet proven)
Attach, in this order: the grey layout from `frame tool stage draw`, one picture per person, then any close-up of an object.

```text
[The look sentence], [shape]. Image 1 sets the room, the camera, and where each figure and object stands and how large it is. The grey shapes in Image 1 are placeholders: repaint each one as the real person or object at the same size and in the same place. The large grey figure at the left is [PERSON], as in Image 2. The small grey figure is [PERSON], as in Image 3. The small white box is [OBJECT], as in Image 4, for its shape only. [Who looks where.] [Whose hand rests on what.] [Light, from where.] Every surface is finished.
```

- Name each grey shape by where it is in the picture.
- Give each picture one job. A close-up is for shape only, never size.
- Every hand rests on or holds something. A hand in the air drifts to the nearest object.

## 2. A clip
The start picture carries the look, so leave the look sentence out: it once turned a cold room amber.

```text
[Camera: still, or one named move with a start and an end.] [Who does what, one action, in plain verbs.] [What it causes.] [How it ends, with something still moving.] AUDIO: [sounds], no music, no speech.
```

- Ask for less than you want. A tilt of 5 to 10 degrees came back as about 40, and a 2x push as about 3.6x.
- Don't write "frozen" or "motionless" for a person. It gives stiff figures.

## 3. One repair
```text
Change only [the thing, by its place in the picture] to [what it should look like]. Keep everything else in the image.
```

## Hands
- Pose the hand so that the detail that matters is in plain view.
- Say what it holds or rests on, and how large it is beside the face. Without that, Grok drew hands far too big.
- Say which way the hand faces. With its back to us and the fingers up, a left hand's thumb is on our right.
- Work out the pose with a real arm before you generate it: where the shoulder is, which way the elbow bends, and where the thumb ends up. An AI has no arm to try it with, so it asks the person to strike the pose and describe it. Near the face, the elbow and sleeve have to be in view, or the arm looks like someone else's.
