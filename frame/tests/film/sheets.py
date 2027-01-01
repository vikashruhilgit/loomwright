"""A good reality sheet and review for an invented shot, shared by the tests."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import reality

GOOD = """Asset: stop shot 1
Facts: stories/stop/story.md
Room: none, this shot is only her hand against the sky
Frame: none yet
Makes: assets/stop_shot1.png
Magic: none
Starts from: opening
Fixed things moved: none
Verdict: POSSIBLE
Reason: She can reach the umbrella easily.

## Real space
The girl stands on the pavement. Her hand is 30 cm from the umbrella, which hangs on the pole at 90 cm.

## Fixed or free
Fixed: pole, pavement
Free: hand, umbrella
The pole is set in the ground.

## Support
The umbrella hangs by its handle on a hook until her hand holds it.

## Cause
Her arm moves her hand 30 cm and it stops when the fingers close.

## Reach
| Moving thing | Target | Real distance (cm) | Pushed by | Reach (cm) |
|---|---|---|---|---|
| hand | umbrella | 30 | arm | 60 |

## Gravity and materials
The umbrella is light and would drop straight down if she let it go.

## Before and after
Before, the umbrella hangs on the hook. After, it is in her hand.

## What the viewer perceives
The pole, the hook and her hand are in one view at one scale.

## Prompt
A girl's hand closes around the handle of a red umbrella hanging on a pole.
"""
THOUGHT = " ".join("The girl stands near the %s pole and the %s %s looks within reach of her arm." % (a, b, c) for a in ("tall", "old", "grey", "plain") for b, c in zip(
    "red light wet closed small curved thin bright".split(), "umbrella handle hook canopy tip strap button fold".split())) + (
    " I measured each gap from the plan, and nothing else moves. Rain would only make her grip slip a little.")      # enough different words, whatever letters the SHA-256 holds


def put(root, name, text):
    os.makedirs(os.path.dirname(os.path.join(root, name)), exist_ok=True)
    with open(os.path.join(root, name), "w") as f:
        f.write(text)


def review(root, sheet, verdict="POSSIBLE", found="hand to umbrella", words=THOUGHT):
    reality.ROOT = root
    put(root, os.path.join(os.path.dirname(sheet), "reviews", os.path.basename(sheet)), "Sheet SHA-256: %s\nVerdict: %s\nContacts found: %s\n\n%s\n" % (
        reality.fingerprint(os.path.join(root, sheet)), verdict, found, words))


def passing(root, story, makes, start="none yet", room=None):
    """Writes a sheet that makes this file, with its review. Returns where."""
    text = GOOD.replace("assets/stop_shot1.png", makes).replace("stories/stop/", "stories/%s/" % story).replace("Frame: none yet", "Frame: " + start)
    if room:
        text = text.replace("Room: none, this shot is only her hand against the sky", "Room: " + room)
    sheet = "episodes/%s/reality/%s.md" % (story, os.path.basename(makes).replace(".", "_"))
    put(root, sheet, text)
    review(root, sheet)
    return sheet
