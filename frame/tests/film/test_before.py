#!/usr/bin/env python3
"""Tests the three checks before a send, on an invented hut with two chairs.

  python3 tests/film/test_before.py
"""
import contextlib
import io
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import cv2
import numpy as np
import before_send as bs
import picture_check as pc
import same_place as sp
import stage

fails = 0
FIXED = {"back_wall": {"x": [0, 400], "y": [0, 250], "z": [-10, 0]}, "left_chair": {"x": [60, 120], "y": [0, 80], "z": [40, 100], "shade": 60},
         "left_chair_arm": {"x": [120, 126], "y": [80, 110], "z": [40, 100], "shade": 220}, "right_chair": {"x": [280, 340], "y": [0, 80], "z": [40, 100], "shade": 60},
         "right_chair_arm": {"x": [274, 280], "y": [80, 110], "z": [40, 100], "shade": 220}}
VIEW = {"place": "hut", "plate": "previz/layouts/hut_blockout.png", "size": [800, 450], "camera": {"x": 200, "y": 120, "z": 380, "f": 700, "cx": 400, "horizon": 225},
        "views": {"full": [0, 0, 800, 450]}, "floor": {"x": [0, 400], "z": [0, 400]}, "landmarks": [["a", [0, 0, 0], [0, 0]]] * 6}
OLD, REF, GREY, SHEET = "assets/one.png", "assets/chair.png", "previz/layouts/hut_blockout.png", "episodes/x/reality/new.md"
GOOD = "Paint both chairs of Image 1 with a red arm on each chair, as in Image 2 and Image 3."
WHY = "I looked at the grey picture and put every thing where it is drawn there. " * 8


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def put(path, d):
    path = os.path.join(sp.ROOT, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(d if isinstance(d, str) else json.dumps(d))


def run(what="check", attach=(GREY, OLD, REF), room="hut"):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        bad = bs.main([what, os.path.join(sp.ROOT, SHEET), "--room", "%s/previz/rooms/%s.json" % (sp.ROOT, room)] + (["--attach", *attach] if attach else []))
    return bad, out.getvalue()


def sheet(prompt):
    put(SHEET, "# S\n\nMakes: assets/new.png\n\n## Prompt\n%s\n" % prompt)


def answer(boxes, more="", verdict="CLEAR", why=WHY, attach=(GREY, OLD, REF)):
    """What a fresh reader might write back."""
    run("brief", attach)
    tag = bs.reading_tag(bs.prompt_of(bs.read(os.path.join(sp.ROOT, SHEET))), list(attach))
    put(bs.reading_path(SHEET), "Prompt SHA-256: %s\nVerdict: %s\n\n%s\n%s\n%s\n" % (tag, verdict, "\n".join("Box: %s | %s" % (n, " ".join("%.3f" % v for v in b)) for n, b in boxes), more, why))


def tests(d):
    rng = np.random.default_rng(4)
    put("previz/places/hut.json", {"fixed": FIXED})
    put("previz/rooms/hut.json", VIEW)
    put("previz/rooms/hut_side.json", dict(VIEW, turn=90, origin=[400, 0], plate="previz/layouts/hut_side_blockout.png"))
    for n in ("hut", "hut_side"):
        os.makedirs(d + "/previz/layouts", exist_ok=True)
        stage.blockout(stage.load_room("%s/previz/rooms/%s.json" % (d, n)), "%s/previz/layouts/%s_blockout.png" % (d, n))
    os.makedirs(d + "/assets")
    for f in (OLD, REF):
        cv2.imwrite(os.path.join(d, f), rng.integers(0, 255, (90, 160, 3), np.uint8))
    sheet(GOOD)
    room = stage.load_room(d + "/previz/rooms/hut.json")
    what, names = stage.seen_by(room)[0], list(FIXED)
    L, R = (bs.planned_box(what, names, n) for n in ("left_chair_arm", "right_chair_arm"))
    fine = [("wall", [0, 0, 1, 1]), ("left chair's arm", L), ("right chair's arm", R)]

    answer(fine)
    bad, text = run()
    say(bad == 0 and "nothing to match yet" in text, "the first picture of a place needs no list" + ("" if not bad else "\n" + text))
    put("episodes/x/reality/old.md", "# S\n\nFrame: %s\nMakes: %s\n\n## 1\n" % (GREY, OLD))
    say("nobody has listed" in run()[1], "later pictures can't be sent until someone lists what the earlier ones show")
    text = run("list", ())[1]
    tag = text.split("Pictures SHA-256: ")[1].split("\n")[0]
    say(not any(w in text for w in ("one.png", "arm on", "hut_blockout", "left_chair")), "the listing brief gives away nothing we planned")
    listed = "Pictures SHA-256: %s\n1 | chairs | each has a red arm on its inner side | earlier_1\n2 | wall | plain boards | earlier_1\n3 | lamp | brass | earlier_1\n" % tag
    put("previz/places/looks/hut.md", listed)
    keep = {"name": "a red arm on each chair", "details": [1], "parts": ["left_chair_arm", "right_chair_arm"], "words": ["red", "arm|armrest"], "boxes": ["arm|armrest"], "shown_in": [REF]}
    looks = lambda **k: put("previz/places/looks/hut.json", {"keep": [dict(keep, **k)], "skip": {"2": "the wall is plain in every plan", "3": "the lamp may be moved"}})
    looks()
    say(run()[0] == 0, "a prompt that says it, with the layout and a picture of it, passes")

    put("previz/places/looks/hut.json", {"keep": [keep], "skip": {"2": "the wall is plain in every plan"}})
    say("Still open" in run()[1] and "3 lamp" in run()[1], "a listed detail nobody has settled is named")
    put("previz/places/looks/hut.json", {"keep": [keep], "skip": {"2": "the wall is plain in every plan", "3": "no"}})
    say(run()[0] == 1, "a detail can't be skipped without a reason")
    looks(parts=["left_chair_arm", "footrest"])
    say("the plan doesn't have footrest" in run()[1], "a detail missing from the plan is caught")
    looks()
    sheet("Paint both chairs of Image 1, as in Image 2 and Image 3.")
    answer(fine)
    text = run()[1]
    say("the prompt doesn't say it (needs: red, arm or armrest)" in text, "a detail missing from the prompt is caught, and named")
    sheet(GOOD.replace("arm ", "alarm "))
    say("needs: arm or armrest" in run()[1], "a word inside another word doesn't count")
    sheet(GOOD)
    answer(fine, attach=(GREY, OLD))
    say("no attached picture shows it" in run(attach=(GREY, OLD))[1], "a detail no attached picture shows is caught")
    put("previz/places/looks/hut.md", listed.replace(tag, "0" * 64))
    say("out of date" in run()[1], "the list goes out of date when the earlier pictures change")
    put("previz/places/looks/hut.md", listed)

    answer(fine, attach=(OLD, REF))
    say("no grey layout of this view" in run(attach=(OLD, REF))[1], "an edit sent without the grey layout is caught")
    side = "previz/layouts/hut_side_blockout.png"
    say("of another view" in run(attach=(side, OLD, REF))[1], "the layout of another view doesn't count")
    grey = cv2.imread(os.path.join(d, GREY))
    cv2.imwrite(os.path.join(d, GREY), grey[:, ::-1] // 2)
    say("layout: %s is out of date" % GREY in run()[1], "a layout the plan no longer draws is caught")
    cv2.imwrite(os.path.join(d, GREY), grey)

    os.remove(os.path.join(d, bs.reading_path(SHEET)))
    say("nobody fresh has read" in run()[1], "a prompt nobody has read is caught")
    text = run("brief")[1]
    say(GOOD in text and not any(w in text for w in ("one.png", "chair.png", "hut_blockout", "left_chair")), "the reader gets the whole prompt and none of our names")
    answer(fine)
    say(run()[0] == 0, "a clear reading in the right places passes")
    put("previz/places/hut.json", {"fixed": dict(FIXED, left_chair_arm_post={"x": [120, 126], "y": [0, 80], "z": [94, 100]}, right_chair_arm_post={"x": [274, 280], "y": [0, 80], "z": [94, 100]})})
    r2 = stage.load_room(d + "/previz/rooms/hut.json")
    both = []
    for n in ("left", "right"):
        a, b = (bs.planned_box(stage.seen_by(r2)[0], list(r2["fixed"]), n + "_chair_arm" + e) for e in ("", "_post"))
        both.append((n + " arm with its post", [min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3])]))
    answer(both)
    say(run()[1].count("where it is in the plan") == 2, "an arm drawn in one box with its post isn't a false alarm")
    put("previz/places/hut.json", {"fixed": FIXED})
    bar = [0.5 * (L[0] + L[2]), L[1], 0.5 * (R[0] + R[2]), L[3]]
    answer(fine[:1] + [("one long arm across the gap", bar)])
    text = run()[1]
    say(text.count("somewhere else than the plan") == 2, "two arms read as one bar across the gap are caught on both chairs")
    answer(fine[:1])
    say(run()[1].count("wouldn't paint one") == 2, "a thing the reader wouldn't paint is caught")
    for name, kw, want in (("a doubt", {"more": "Doubt: on each chair | one each | one shared", "verdict": "TWO READINGS"}, "1 doubt, 0 answered"), ("a doubt under a CLEAR verdict", {"more": "Doubt: a | b | c"}, "1 doubt, 0 answered"),
                           ("a disagreement and no doubt", {"verdict": "TWO READINGS"}, "disagree"),
                           ("no reasoning", {"why": "Fine."}, "no real reasoning"), ("an odd verdict", {"verdict": "looks good"}, "no clear verdict")):
        answer(fine, **kw)
        bad, text = run()
        say(bad >= 1 and want in text, "a reading with %s doesn't pass" % name)
    answer(fine, more="Doubt: red | dark | bright", verdict="TWO READINGS")
    tag = bs.reading_tag(GOOD, [GREY, OLD, REF])
    reply = lambda t, why: put(bs.reading_path(SHEET)[:-3] + ".json", {"prompt": t, "answers": {"1": why}})
    reply(tag, "either red is fine here")
    say(run()[0] == 0 and "either red is fine" in run()[1], "a doubt answered with a reason passes, and the answer is shown")
    for t, why, name in ((tag, "ok", "no reason"), ("0" * 64, "either red is fine here", "an answer to an older prompt")):
        reply(t, why)
        say(run()[0] == 1, "  but not with " + name)
    put("previz/places/looks/hut.json", {"keep": [keep], "skip": {}, "todo": [{"name": "the lamp"}]})
    try:
        run()
        why = ""
    except SystemExit as e:
        why = str(e.code)
    say("still to do" in why, "a detail still to do with parts missing stops with a reason")
    put("previz/places/looks/hut.json", {"keep": [keep], "skip": {"2-2": "the wall is plain in every plan"}, "todo": [{"name": "the lamp", "details": ["3-3"], "views": ["hut"]}]})
    answer(fine)
    say("the plan doesn't have it yet" in run()[1], "a detail still to be planned stops the views that show it")
    looks()
    sheet(GOOD + " Hurry.")
    say("reading is out of date" in run()[1], "changing one word of the prompt needs a new reading")


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    stage.ROOT = sp.ROOT = pc.ROOT = bs.ROOT = tmp
    tests(tmp)
print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
