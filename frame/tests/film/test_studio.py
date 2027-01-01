#!/usr/bin/env python3
"""Tests the one command, by taking an invented story from nothing to a finished film. Mac only, for the voices.

  python3 tests/film/test_studio.py
"""
import contextlib
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(HERE, "film"))
import studio

fails = 0


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%s  %s%s" % ("ok  " if ok else "FAIL", text, "\n" + str(more) if not ok else ""))


def go(*args):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            end = studio.main(list(args))
        except SystemExit as e:
            end = str(e.code)
    return out.getvalue(), end


def now():
    return json.loads(go("next", "kite", "--json")[0])


def ff(*a):
    subprocess.run(["ffmpeg", "-v", "error", "-y"] + [str(x) for x in a], check=True)


with tempfile.TemporaryDirectory() as d:
    d = os.path.realpath(d)
    studio.ROOT = d
    S = d + "/stories/kite/"

    def put(name, text):
        with open(S + name, "w") as f:
            f.write(text if isinstance(text, str) else json.dumps(text))

    yes = lambda thing: go("approve", "kite", thing, "--words", "Yes, that one.")
    say("no project called kite" in str(go("next", "kite")[1]), "a project that isn't there says how to start")
    go("new", "kite", "--style", "painted", "--kind", "test", "--seconds", "5:9")
    say(now()["step"] == "brief" and not now()["needs_the_person"], "a new story starts at the brief")
    say("isn't ready" in str(yes("brief")[1]), "a blank brief can't be approved")
    put("brief.md", "A girl wants her kite back.")
    say(now()["needs_the_person"], "a written brief waits for the person")
    say("we're on brief" in str(yes("script")[1]), "a later step can't be approved first")
    say("plain yes" in str(go("approve", "kite", "brief", "--words", "no, I hate it")[1]), "a no isn't an approval")
    say("what the person said" in str(go("approve", "kite", "brief", "--words", " ")[1]), "an approval needs the person's words")
    yes("brief")
    put("story.md", "The kite is 60 cm wide.")
    yes("story")
    say(now()["step"] == "script", "approved steps move it on")
    put("script.md", "**[Shot 1 — THE HILL, 3 s]**\n* *Action:* A kite falls.\n\n**[Shot 2 — THE GIRL, 1 s]**\n* *Action:* She looks up.\n**ANA:** I can still see it from all the way over here, you know.\n")
    say("timing doesn't work" in now()["faults"][0], "a line too long for its shot stops the script", now())
    put("script.md", "**[Shot 1 — THE HILL, 3 s]**\n* *Action:* A kite falls.\n\n**[Shot 2 — THE GIRL, 3 s]**\n* *Action:* She looks up.\n**ANA:** There it is.\n")
    say(now()["needs_the_person"], "a script that fits is ready", now())
    yes("script")
    say("tool rough_cut" in now()["run"][0], "then it asks for a rough cut", now())
    ff("-f", "lavfi", "-i", "color=s=320x180:d=6", S + "rough_cut.mp4")
    yes("roughcut")
    ff("-f", "lavfi", "-i", "testsrc2=s=1920x1080", "-frames:v", 1, d + "/look.png")
    put("look.md", "Thick paint.\n- `look.png`\n- `later.png`\n")
    say("later.png isn't there" in " ".join(now()["faults"]), "a look picture that isn't there is named", now())
    put("look.md", "Thick paint.\n- `look.png`\n")
    say(now()["needs_the_person"] and "look.png" in now()["do"], "each look picture needs its own yes", now())
    yes("look.png"), yes("look")
    put("cast.md", "| Ana | 2 | `look.png` |")
    yes("cast")
    say(now()["step"] == "pictures" and "Choose how Shot 1" in now()["do"], "then a route for each shot", now())
    go("plan", "kite", "1", "--route", "still"), go("plan", "kite", "2", "--route", "clip")
    say("Make Shot 1's picture" in now()["do"], "then its picture", now())
    ff("-f", "lavfi", "-i", "testsrc2=s=1920x1080", "-frames:v", 1, d + "/one.png")
    say("name the fault" in str(go("take", "kite", "1", "one.png", "--result", "rejected")[1]), "a rejection has to say why")
    for _ in "ab":
        go("take", "kite", "1", "one.png", "--result", "rejected", "--why", "two kites, not one")
    say("Change the plan" in now()["do"], "two rejections change the plan, not the words", now())
    say("change the plan before" in str(go("take", "kite", "1", "one.png", "--result", "kept")[1]), "a third try can't slip past that")
    say("what is different" in str(go("plan", "kite", "1", "--why", "try harder")[1]), "a new plan has to say what changed")
    go("plan", "kite", "1", "--why", "One kite, seen from below, against plain sky")
    say("Make Shot 1's picture" in now()["do"], "a new plan allows new tries", now())
    go("take", "kite", "1", "one.png", "--result", "kept"), yes("one.png")
    go("take", "kite", "2", "look.png", "--result", "kept")
    say(now()["step"] == "clips" and "Shot 2" in now()["do"], "clips come only after every picture, and a still needs none", now())
    ff("-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=24:d=4", "-f", "lavfi", "-i", "sine=d=4", "-shortest", d + "/two.mp4")
    go("take", "kite", "2", "two.mp4", "--result", "kept")
    say("tool film clip two.mp4" in now()["run"][0], "a clip is measured before it's shown", now())
    yes("two.mp4")
    go("take", "kite", "2", "two.mp4", "--result", "rejected", "--why", "her hand has six fingers")
    say(now()["step"] == "clips" and "two.mp4" not in json.load(open(S + "approvals.json")), "rejecting an approved clip takes its approval away", now())
    go("take", "kite", "2", "two.mp4", "--result", "kept"), yes("two.mp4")
    edit = {"format": "youtube", "pictures": [{"shot": "1", "file": "one.png", "out": 3}], "sound": []}
    put("edit.json", edit)
    say("missing 2" in now()["faults"][0], "an edit with a missing shot is stopped", now())
    edit["pictures"].append({"shot": "2", "file": "look.png", "out": 3})
    put("edit.json", edit)
    say("the approved one is two.mp4" in " ".join(now()["faults"]), "an unapproved file in the edit is stopped", now())
    edit["pictures"][1] = {"shot": "2", "file": "two.mp4", "out": 3, "sound": 0}
    put("edit.json", dict(edit, format="vertical"))
    say("for vertical, and the project is for youtube" in " ".join(now()["faults"]), "an edit for another format is stopped", now())
    put("edit.json", dict(edit, pictures=[edit["pictures"][0], {"shot": "2", "file": "two.mp4", "out": 3}]))
    say("no voice in it" in " ".join(now()["faults"]), "an edit that forgot the spoken line is stopped", now())
    ff("-f", "lavfi", "-i", "sine=f=90:d=6", d + "/hum.wav"), ff("-f", "lavfi", "-i", "sine=f=90:d=6", "-af", "volume=0.01", d + "/faint.wav")
    edit["sound"] = [{"file": "hum.wav", "role": "ambience", "gain": -6}, {"file": "faint.wav", "role": "ambience", "gain": -6}]
    put("edit.json", dict(edit, pictures=[dict(edit["pictures"][0], out=9), edit["pictures"][1]]))
    go("cut", "kite")
    say("plan is 5 to 9" in " ".join(now()["faults"]), "a film longer than planned is stopped", now())
    put("edit.json", edit)
    text, end = go("cut", "kite")
    say(not end, "the film is made", text)
    say("faint.wav, is 40 dB under" in text and "hum.wav, is" not in text, "a sound nobody would hear needs a look", text)
    say(now()["step"] == "edit" and now()["needs_the_person"], "then the person watches it", now())
    yes("edit")
    with open(d + "/hum.wav", "ab") as f:
        f.write(b"xx")
    say(now()["step"] == "edit" and "newer than the film" in str(now()["faults"]), "a changed sound reopens the edit", now())
    go("cut", "kite"), yes("edit")
    say("realistic" in now()["do"], "then labels and rights", now())
    p = json.load(open(S + "project.json"))
    p["release"] = {"realistic": True, "labelled": False, "rights": "Read by Ana, 1 May", "credits": "none"}
    put("project.json", p)
    say("labelled as AI" in now()["do"], "a realistic film can't go out unlabelled", now())
    p["release"]["labelled"] = True
    put("project.json", p)
    yes("release")
    say(now()["finished"], "finished", now())
    p["release"]["realistic"] = False
    put("project.json", p)
    say(now()["step"] == "release", "changed release facts need a new yes", now())
    with open(d + "/one.png", "ab") as f:
        f.write(b"x")
    say(now()["step"] == "pictures" and "changed since" in now()["do"], "a picture changed after approval goes back to it", now())
    say("tries recorded" in go("status", "kite")[0], "status shows the tries")

# the worked example in the guide has to work as written
import re
import stage
with tempfile.TemporaryDirectory() as d:
    text = open(os.path.join(HERE, "skills", "frame", "references", "film", "planning-files.md")).read()
    for name, block in re.findall(r"^## \d[^\n]*?`(previz/[^`]+)`.*?```json\n(.*?)```", text, re.M | re.S):
        os.makedirs(os.path.dirname(os.path.join(d, name)), exist_ok=True)
        with open(os.path.join(d, name), "w") as f:
            f.write(block)
    stage.ROOT, out = d, io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            os.makedirs(d + "/previz/layouts")
            stage.blockout(stage.load_room(d + "/previz/rooms/bus_stop_wide.json"), d + "/previz/layouts/bus_stop_wide_blockout.png")
            end = stage.main(["check", d + "/previz/scenes/red_umbrella_01.json"])
        except SystemExit as e:
            end = str(e.code)
    say(not end, "the guide's own example passes", out.getvalue() + str(end))

print("%d failed" % fails)
sys.exit(bool(fails))
