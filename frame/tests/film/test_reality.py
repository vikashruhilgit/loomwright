#!/usr/bin/env python3
"""Tests the reality check on an invented bus stop.

  python3 tests/film/test_reality.py
"""
import contextlib
import io
import os
import re
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import reality as r
import sheets
from sheets import GOOD, THOUGHT

fails = 0
def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%s  %s%s" % ("ok  " if ok else "FAIL", text, "" if ok else "\n" + str(more)))


def go(*a):
    o = io.StringIO()
    with contextlib.redirect_stdout(o):
        try:
            code = r.main(list(a))
        except SystemExit as e:
            code = str(e.code)
    return code, o.getvalue()


with tempfile.TemporaryDirectory() as d:
    r.ROOT = d = os.path.realpath(d)
    os.makedirs(d + "/stories/stop")
    SHEET = "episodes/stop/reality/stop_shot1.md"

    put = lambda name, text: sheets.put(d, name, text)
    review = lambda *a, **k: sheets.review(d, SHEET, *a, **k)
    put("stories/stop/story.md", "On the last night of winter the umbrella floats by itself.")
    say(go("new", "stop", "1")[0] == 0 and go("check", SHEET)[0] == 1, "a new sheet is blank, and a blank sheet doesn't pass")
    say("already there" in str(go("new", "stop", "1")[0]), "it never overwrites a sheet")
    blank = open(os.path.join(d, SHEET)).read()
    say(all("## " + s in blank.lower() for s in r.SECTIONS + ["prompt"]), "the blank sheet has every part")
    say("Makes: assets/stop_shot1.png" in blank and "Asset: assets/stop_shot1.png" in blank, "a shot's number alone means that shot's picture")
    go("new", "stop", "assets/stop_shot1.mp4")
    clip = open(d + "/episodes/stop/reality/stop_shot1_clip.md").read()
    say("Makes: assets/stop_shot1.mp4" in clip and "Frame: [[" in clip, "a clip gets a sheet of its own, and it asks what picture it starts from", clip[:300])
    say("Stopped" in str(go("new", "stop", "../x.png")[0]) and "Stopped" in str(go("new", "stop", "assets/a b.png")[0]), "a file outside assets/, or with a space in its name, is refused")
    put(SHEET, GOOD)
    code, t = go("check", SHEET)
    say(code == 1 and "nobody fresh" in t, "a good sheet still needs someone fresh", t)
    code, t = go("brief", SHEET)
    say(code == 0 and r.fingerprint(os.path.join(d, SHEET)) in t and "stories/stop/story.md" in t, "the brief names the sheet, the facts and this exact version", t)
    review()
    code, t = go("check", SHEET)
    say(code == 0, "a good sheet with a good review passes", t)
    for name, kw, want in (("a refusal", {"verdict": "NOT POSSIBLE"}, "didn't say POSSIBLE"), ("a review with no reasoning", {"words": "Fine."}, "no real reasoning")):
        review(**kw)
        code, t = go("check", SHEET)
        say(code == 1 and want in t, name + " stops it", t)
    review("NOT POSSIBLE")
    say("check that the problem is really gone" in go("brief", SHEET)[1], "the next reviewer is told about a refusal")
    review()
    put("stories/stop/story.md", "On the last night of winter the umbrella floats by itself. She is small.")
    say("changed after the review" in go("check", SHEET)[1], "changing the story's facts needs a new review")
    for name, old, new, want in (
            ("an arm that is too short", "| 30 | arm | 60 |", "| 30 | arm | 20 |", "can reach 20 cm"),
            ("a fixed thing that moves", "| hand | umbrella | 30", "| pole | umbrella | 30", "is fixed"),
            ("a fixed thing called free", "Free: hand, umbrella", "Free: hand, pole", "built in"),
            ("a push by nothing real", "| arm |", "| keyframe |", "nothing real pushes"),
            ("a distance Real space never gives", "| 30 | arm", "| 31 | arm", "no sentence"),
            ("a distance in pixels", "| 30 | arm", "| 30 px | arm", "real distance"),
            ("magic the story doesn't have", "Magic: none", 'Magic: "the girl can fly over all the houses"', "Magic is"),
            ("a sheet that calls itself impossible", "Verdict: POSSIBLE", "Verdict: NOT POSSIBLE", "own verdict"),
            ("a part with no reasoning", "The umbrella hangs by its handle on a hook until her hand holds it.", "None", "no real reasoning"),
            ("a clip with no first picture", "stop_shot1.png", "stop_shot1.mp4", "starts from a picture"),
            ("a picture that isn't there", "Frame: none yet", "Frame: assets/gone.png", "isn't there")):
        put(SHEET, GOOD.replace(old, new))
        code, t = go("check", SHEET)
        say(old in GOOD and code == 1 and want in t, name + " is caught", t)
    put(SHEET, GOOD.replace("Magic: none", 'Magic: "the umbrella floats by itself"'))
    say("Magic is" not in go("check", SHEET)[1], "magic the story does have is fine")
    put(SHEET, GOOD.replace("Room: none, this shot is only her hand against the sky\n", ""))
    review()
    say("needs a line 'Room:" in go("check", SHEET)[1], "a picture has to say which planned place it shows")
    put(SHEET, re.sub(r"## Reach\n.*?\n\n", "## Reach\nContacts: none, because nothing in this view touches anything else\n\n", GOOD, flags=re.S))
    review()
    say("the reviewer found" in go("check", SHEET)[1], "a contact the sheet left out is caught")
print("\n%d failed" % fails)
sys.exit(bool(fails))
