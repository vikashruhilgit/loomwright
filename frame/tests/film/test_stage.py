#!/usr/bin/env python3
"""Replays logged staging failures through stage.py. Each must be caught, and the good staging must pass.

  python3 tests/film/test_stage.py
"""
import copy
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import cv2
import numpy as np
import stage

HERE = os.path.dirname(os.path.abspath(__file__))
ROOM = stage.load(os.path.join(HERE, "kitchen", "room.json"))
CANON = {"cup": {"w": 8, "h": 6}}
AS_WRITTEN = stage.load(os.path.join(HERE, "kitchen", "scene.json"))
GOOD = copy.deepcopy(AS_WRITTEN)     # plus the lean his reach turned out to need
next(p for p in GOOD["people"] if p["name"] == "father")["lean"] = 7


def person(s, n):
    return next(p for p in s["people"] if p["name"] == n)


def prop(s, n):
    return next(p for p in s["props"] if p["name"] == n)


def cup_reaches_tap(s):         # tipping on its foot, the cup must strike the tap
    s["contacts"] = [{"a": "cup", "b": "tap", "reach": 10, "by": "tipping on its foot"}]


def tap_moved(s):               # the rig moved the fixed tap to the cup
    s["props"].append({"name": "tap", "w": 6, "h": 17, "d": 10, "at": [97, 96, -4], "held": True})


def arm_with_no_body(s):        # an arm shows, but its owner has no place
    del person(s, "father")["at"]


def body_in_counter(s):         # the only place behind the boy is the counter
    person(s, "father")["at"] = [58, -20]


def hovering_hand(s):           # an open hand held in the air
    person(s, "father")["hands"] = [{"at": [81, 130, 5]}]


def face_from_behind(s):        # he faces the cup at the back, the prompt wants his profile
    person(s, "boy").update(faces=178, show="profile")


def pot_end_on(s):              # the pot points about 9 degrees off straight in
    prop(s, "teapot")["axis"] = 171


def tap_behind_cup(s):          # cup and tap line up from this camera
    prop(s, "cup")["at"][0] = 118


def cup_too_big(s):             # cup as wide as the teapot
    prop(s, "cup").update(w=18, h=14, d=18)


def long_push(s):               # the push enlarged the cup about 5 times
    s["push"] = 5


CASES = [(cup_reaches_tap, "can't touch tap"), (tap_moved, "part of the room"), (arm_with_no_body, "no place to stand"),
         (body_in_counter, "inside the counter"), (hovering_hand, "hovers"), (face_from_behind, "should show profile"),
         (pot_end_on, "seen from the side"), (tap_behind_cup, "line up"), (cup_too_big, "the story says"), (long_push, "enlarges")]
# sizes measured on the takes in the full plate, attempt 5 or 6. The room gives the right-hand side.
DRAWN = [("boy", "head.w", 190), ("teapot", "w", 140), ("cup", "w", 105)]


def main():
    fails = 0

    def say(ok, text):
        nonlocal fails
        fails += not ok
        print("%s  %s" % ("ok  " if ok else "FAIL", text))
    say(all(d <= stage.ROOM_PX for _, d in stage.check_room(ROOM)), "the kitchen matches its plate")
    bad, _ = stage.check(GOOD, ROOM, CANON)
    say(not bad, "good staging passes %s" % (bad or ""))
    bad, _ = stage.check(AS_WRITTEN, ROOM, CANON)
    say(any("father's hand is 74 cm" in b for b in bad), "without a lean the father's arm is 2 cm short, and that is caught")
    for change, want in CASES:
        s = copy.deepcopy(GOOD)
        change(s)
        bad, _ = stage.check(s, ROOM, CANON)
        say(any(want in b for b in bad), "%s caught: %s" % (change.__name__, bad[0] if bad else "NOTHING"))
    exp = stage.sizes(dict(GOOD, view="full"), ROOM)
    for n, part, px in DRAWN:
        say(px / exp[n][part] - 1 > stage.SIZE_OFF, "%s drawn %.2f times too big is caught" % (n, px / exp[n][part]))
    # Attempt 7's father and teapot were judged right, on the close crop.
    exp = stage.sizes(GOOD, ROOM)
    for n, part, px in (("father", "head.h", 217), ("teapot", "w", 157)):
        say(abs(px / exp[n][part] - 1) <= stage.SIZE_OFF, "%s at the right size passes (%.2f)" % (n, px / exp[n][part]))
    # Sizes from a scene that disagrees with the story must not be used: a 9 cm cup hid part of a real 1.4x fault.
    stale = copy.deepcopy(GOOD)
    prop(stale, "cup").update(w=9, h=8, d=9)
    keep, stage.load_scene = stage.load_scene, lambda _: (stale, ROOM)
    with tempfile.TemporaryDirectory() as d:
        os.makedirs(d + "/previz")
        with open(d + "/previz/canon.json", "w") as f:
            json.dump(CANON, f)
        root, stage.ROOT = stage.ROOT, d
        same, stage.same_camera = stage.same_camera, lambda *_: 1
        cv2.imwrite(d + "/any.png", np.zeros((1008, 1792, 3), np.uint8))
        say(stage.main(["measure", "x", d + "/any.png", "cup.w=100"]) == 2, "measure stops when the scene disagrees with the story")
        stage.ROOT, stage.same_camera = root, same
    stage.load_scene = keep
    moved = copy.deepcopy(ROOM)
    moved["camera"]["y"] -= 40
    say(any(d > stage.ROOM_PX for _, d in stage.check_room(moved)), "a wrong camera is caught")
    lost = {"people": [{"name": "ada", "at": [0, 100], "on": "bennch"}]}
    try:
        stage.draw(lost, ROOM, os.devnull, True)
        why = ""
    except SystemExit as e:
        why = str(e.code)
    say("ada is on bennch" in why, "drawing stops when someone sits on a thing that isn't there")
    edge = (stage.load_scene, stage.sizes, stage.same_camera, stage.check)
    stage.load_scene, stage.sizes, stage.same_camera, stage.check = lambda *a: ({}, ROOM), lambda *a: {"cup": {"top.y": 0}}, lambda *a: 1, lambda *a: ([], [])
    try:
        stage.main(["measure", "x", "y.png", "cup.top.y=5"])
        why = ""
    except SystemExit as e:
        why = str(e.code)
    stage.load_scene, stage.sizes, stage.same_camera, stage.check = edge
    say("picture's edge" in why, "a size measured from the picture's edge stops with a reason")
    print("%d failed" % fails)
    return int(bool(fails))


if __name__ == "__main__":
    sys.exit(main())
