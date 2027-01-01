#!/usr/bin/env python3
"""Tests one plan per place, and the same-place review, on an invented place.

  python3 tests/film/test_place.py
"""
import contextlib
import io
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import numpy as np
import cv2
import same_place as sp
import stage

fails = 0
CAM = {"x": 200, "y": 120, "z": 380, "f": 700, "cx": 400, "horizon": 225}
VIEW = {"plate": "previz/layouts/x.png", "size": [800, 450], "camera": CAM, "views": {"full": [0, 0, 800, 450]},
        "floor": {"x": [0, 400], "z": [0, 400]}, "landmarks": [["a", [0, 0, 0], [0, 0]]] * 6}
FIXED = {"back_wall": {"x": [0, 400], "y": [0, 250], "z": [-10, 0]}, "right_wall": {"x": [400, 410], "y": [0, 250], "z": [0, 400]},
         "stove": {"x": [330, 400], "y": [0, 90], "z": [40, 110], "shade": 60}, "door": {"x": [80, 170], "y": [0, 200], "z": [0, 1], "shade": 40}}


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def put(path, d):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(d if isinstance(d, str) else json.dumps(d))


def stopped(f):
    try:
        with contextlib.redirect_stdout(io.StringIO()):
            f()
    except SystemExit as e:
        return str(e)
    return ""


def place_tests(d):
    room = lambda n, **more: (put("%s/previz/rooms/%s.json" % (d, n), dict(VIEW, **more)), "%s/previz/rooms/%s.json" % (d, n))[1]
    put(d + "/previz/places/hut.json", {"fixed": FIXED})
    views = {t: stage.load_room(room("hut_%d" % t, place="hut", turn=t, origin=o)) for t, o in ((0, [0, 0]), (90, [400, 0]), (180, [400, 400]), (270, [0, 400]))}
    say(all(set(r["fixed"]) == set(FIXED) for r in views.values()), "every view has every fixed thing in the place")
    same = all(abs(np.prod([np.ptp(r["fixed"][n][k]) for k in "xyz"]) - np.prod([np.ptp(FIXED[n][k]) for k in "xyz"])) < 1e-6 for r in views.values() for n in FIXED)
    say(same, "turning a view keeps every size")
    mid = lambda r, n: np.array([np.mean(r["fixed"][n][k]) for k in "xyz"])
    cross = lambda r: np.cross(mid(r, "stove") - mid(r, "door"), mid(r, "back_wall") - mid(r, "door"))[1]
    say(all(cross(r) * cross(views[0]) > 0 for r in views.values()), "no view is a mirror image")
    say(all("stove" in stage.shares(views[t]) for t in (0, 90)) and "stove" not in stage.shares(dict(views[180], camera=dict(CAM, z=250))), "the stove shows where it should, and not when it's behind the camera")
    dawn = "%s/previz/rooms/hut_dawn.json" % d
    put(dawn, {"same_as": "hut_0", "shades": {"door": 210}, "plate": "p.png"})
    say(stage.load_room(dawn)["fixed"]["door"]["shade"] == 210 and stage.load_room(dawn)["camera"] == CAM, "a dawn version changes only the shades")
    put(d + "/previz/places/hut.json", {"fixed": dict(FIXED, window={"x": [200, 300], "y": [90, 180], "z": [0, 1], "shade": 200})})
    say(all("window" in stage.load_room("%s/previz/rooms/hut_%s.json" % (d, t))["fixed"] for t in (0, 90, 180, 270, "dawn")), "a window added to the place appears in every view")
    for name, f, want in (
            ("a second hand-written plan of the same place", lambda: stage.load_room(room("hut_other", fixed=FIXED)), "one plan for that place"),
            ("a view with fixed things of its own", lambda: stage.load_room(room("hut_x", place="hut", fixed=FIXED)), "fixed things of its own"),
            ("a turn of 45", lambda: stage.load_room(room("hut_x", place="hut", turn=45)), "turn of 0, 90"),
            ("a shade for something that isn't there", lambda: stage.load_room(room("hut_x", place="hut", shades={"sofa": 9})), "doesn't have: sofa"),
            ("a dawn version that moves the camera", lambda: (put(d + "/previz/rooms/hut_y.json", {"same_as": "hut_0", "camera": CAM}), stage.load_room(d + "/previz/rooms/hut_y.json")), "can only change"),
            ("a camera inside a wall", lambda: stage.seen_by(dict(views[0], camera=dict(CAM, x=405, z=200))), "inside the right_wall")):
        say(want in stopped(f), "%s is refused" % name)
    say(stage.load_room(room("barn", fixed=FIXED))["fixed"] == FIXED, "a place with a single view can still keep its own list")


def review_tests(d):
    rng = np.random.default_rng(2)
    for n in ("one", "two", "new", "field", "no", "close"):
        os.makedirs(d + "/assets", exist_ok=True)
        cv2.imwrite("%s/assets/%s.png" % (d, n), rng.integers(0, 255, (90, 160, 3), np.uint8))
    put(d + "/previz/scenes/ana.json", {"room": "hut_90"})
    for name, frame, made in (("a", "previz/layouts/hut_0_blockout.png", "one"), ("b", "previz/layouts/ana.png", "two"), ("c", "previz/layouts/barn_blockout.png", "field"),
                              ("d", "previz/layouts/hut_180_blockout.png", "no"), ("e", "assets/two.png", "close"), ("f", "previz/layouts/hut_0_blockout.png", "never_made")):
        put("%s/episodes/x/reality/%s.md" % (d, name), "# S\n\nFrame: %s\nMakes: assets/%s.png\n\n## 1\nFrame: assets/field.png\n" % (frame, made))
    put(d + "/stories/x/shots.json", {"1": {"takes": [{"file": "assets/no.png", "result": "rejected"}]}})
    new, room = d + "/assets/new.png", "hut_0.json"
    got = {os.path.basename(p) for p in sp.earlier(new, "hut")}
    say(got == {"one.png", "two.png", "close.png"}, "it finds every picture of the place by itself, not other places or rejected ones: %s" % sorted(got))

    was = sp.earlier(new, "hut")
    for i, p in enumerate(was):
        os.utime(os.path.join(d, p), (1e9 + i * 100, 1e9 + i * 100))
    say(sp.earlier(new, "hut") == was, "new file dates, as in a copied project, don't change the order")

    def run(what, picture=new, r=room):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = sp.main([what, picture, "--room", r])
        return code, out.getvalue()
    say(run("check")[0] == 1, "a picture nobody has compared is a MISS")
    say(run("check", d + "/assets/field.png", "barn.json")[0] == 0, "the first picture of a place has nothing to compare with")
    text = run("brief")[1]
    tag, out = text.split("Pictures SHA-256: ")[1].split("\n")[0], d + "/" + sp.report_path("hut", new)
    say(not any(w in text for w in ("one.png", "two.png", "hut_0")), "the brief gives away none of our file names")
    words = "the wall and the door stand in the same corner " * 20
    for verdict, code in (("SAME PLACE", 0), ("NOT THE SAME PLACE", 1), ("SAME PLACE, WITH DIFFERENCES", 1), ("CAN'T TELL", 1), ("CAN’T TELL", 1), ("fine", 1), ("**SAME PLACE**", 0)):
        put(out, "Pictures SHA-256: %s\nVerdict: %s\n\n%s" % (tag, verdict, words))
        say(run("check")[0] == code, "a verdict of %s %s" % (verdict, "passes" if code == 0 else "doesn't pass"))
    put(out, "Pictures SHA-256: %s\nVerdict: SAME PLACE, WITH DIFFERENCES\n\n%s" % (tag, words))
    say(run("check")[1].startswith("UNSURE"), "differences in the same place go to the user, not straight to a refusal")
    put(out, "Pictures SHA-256: %s\nVerdict: SAME PLACE\nLooks right.\n" % tag)
    say(run("check")[0] == 1, "a verdict with no reasoning doesn't pass")
    put(out, "Pictures SHA-256: %s\nVerdict: SAME PLACE\n\n%s" % (tag, words))
    cv2.imwrite(d + "/assets/one.png", np.zeros((90, 160, 3), np.uint8))
    say("out of date" in run("check")[1], "a review goes out of date when an earlier picture changes")


def loop_test(tmp):
    os.makedirs(tmp + "/previz/rooms", exist_ok=True)
    for a, b in (("loop_a", "loop_b"), ("loop_b", "loop_a")):
        with open("%s/previz/rooms/%s.json" % (tmp, a), "w") as f:
            f.write('{"same_as": "%s"}' % b)
    try:
        sp.place_of("loop_a")
        why = ""
    except SystemExit as e:
        why = str(e.code)
    say("only point at each other" in why, "two rooms that point at each other stop with a reason")
    for a in ("loop_a", "loop_b"):
        os.remove("%s/previz/rooms/%s.json" % (tmp, a))


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    stage.ROOT = sp.ROOT = tmp
    place_tests(tmp)
    review_tests(tmp)
    loop_test(tmp)
print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
