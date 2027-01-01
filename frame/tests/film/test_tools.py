#!/usr/bin/env python3
"""Tests the staging and style tools on an invented room, so no story's files can break them.

  python3 tests/film/test_tools.py
"""
import contextlib
import copy
import io
import json
import os
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "film"))
import cv2
import numpy as np
import measure_style
import stage

CAM = {"x": 110, "y": 160, "z": 480, "f": 1500, "cx": 800, "horizon": 300}
SPOTS = [[0, 80, 0], [200, 80, 0], [0, 80, -50], [200, 80, -50], [100, 200, -50], [60, 0, 0], [150, 0, 60]]
ROOM = {"plate": "plate.png", "size": [1600, 900], "camera": CAM, "views": {"full": [0, 0, 1600, 900]},
        "floor": {"x": [-60, 260], "z": [0, 300]}, "fixed": {"desk": {"x": [0, 200], "y": [0, 80], "z": [-50, 0]}}}
SCENE = {"room": "lab", "people": [
    {"name": "ana", "h": 170, "w": 44, "d": 24, "head": [16, 22], "at": [60, 30], "faces": 180, "show": "back", "hands": [{"at": [75, 80, -6], "on": "desk"}]},
    {"name": "bo", "h": 180, "w": 48, "d": 26, "head": [17, 23], "at": [190, 90], "faces": 0, "show": "face", "on": "chair", "pose": "sit"}],
    "props": [{"name": "chair", "w": 45, "h": 45, "d": 45, "at": [190, 0, 90], "on": "floor"},
              {"name": "mug", "w": 9, "h": 10, "d": 9, "at": [120, 80, -20], "on": "desk"}],
    "picture": [["bo", "right of", "ana"]]}
fails = 0


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def run(*args):
    """Exit code and words, whether the tool returned or stopped itself. A crash is a failure of the tool."""
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out):
            code = stage.main(list(args))
    except SystemExit as e:
        return 1, out.getvalue() + str(e.code)
    except Exception as e:
        return 99, "CRASH %r" % e
    return code, out.getvalue()


def main():
    with tempfile.TemporaryDirectory() as tmp:
        stage.ROOT = tmp
        os.makedirs(tmp + "/previz/rooms")
        os.makedirs(tmp + "/assets")
        rng = np.random.default_rng(1)
        plate = cv2.resize(rng.integers(40, 220, (45, 80, 3), np.uint8), (1600, 900), interpolation=cv2.INTER_CUBIC)
        cv2.imwrite(tmp + "/plate.png", plate)
        room = dict(ROOM, landmarks=[["spot %d" % i, p, [round(v) for v in stage.project(ROOM, p)[:2]]] for i, p in enumerate(SPOTS)])
        scene_file, room_file = tmp + "/scene.json", tmp + "/previz/rooms/lab.json"

        def put(path, d):
            with open(path, "w") as f:
                json.dump(d, f)

        def check(change, command="check", *more):
            s = copy.deepcopy(SCENE)
            change(s)
            put(scene_file, s)
            return run(command, scene_file, *more)
        put(room_file, room)
        put(tmp + "/previz/canon.json", {"mug": {"w": 9, "h": 10}})

        code, words = check(lambda s: None)
        say(code == 0, "a good scene passes, with one person seated %s" % (words.strip() if code else ""))
        for name, change, want in [
            ("a misspelt word", lambda s: s["people"][0].update(hand=s["people"][0].pop("hands")), "isn't a word this tool knows"),
            ("a missing value", lambda s: s["people"][0].pop("faces"), "'faces' is missing"),
            ("a negative width", lambda s: s["people"][0].update(w=-40), "can't be right"),
            ("a wrong view word", lambda s: s["people"][0].update(show="side"), "can't be right"),
            ("a wrong relation", lambda s: s["picture"][0].__setitem__(1, "right off"), "picture: write"),
            ("two things with one name", lambda s: s["props"][1].update(name="chair"), "both called chair"),
            ("a third hand", lambda s: s["people"][0].update(hands=s["people"][0]["hands"] * 3), "has 3 hands"),
            ("sitting on nothing", lambda s: s["people"][1].pop("on"), "doesn't name a seat"),
            ("a pour with no spout", lambda s: s.update(pours=[{"from": "mug", "into": "chair"}]), "needs a 'spout'"),
            ("an unknown room", lambda s: s.update(room="attic"), "can't read"),
            ("an unknown view", lambda s: s.update(view="close"), "no view called"),
            ("an empty scene", lambda s: (s.pop("people"), s.pop("props")), "nothing to check"),
            ("a hand past its reach", lambda s: s["people"][0]["hands"][0].update(at=[190, 80, -6]), "from the shoulder"),
            ("a seated reach as if standing", lambda s: s["people"][1].update(hands=[{"at": [190, 200, 60], "on": "ana"}]), "from the shoulder"),
            ("an elbow that breaks the bones", lambda s: s["people"][0]["hands"][0].update(elbow=[75, 90, 60]), "should be about"),
            ("a size against canon", lambda s: s["props"][1].update(w=14), "the story says 9"),
            ("a prop on air", lambda s: s["props"][1].update(at=[120, 95, -20]), "off the top of the desk"),
        ]:
            code, words = check(change)
            say(code == 1 and want in words, "%s is caught%s" % (name, "" if want in words else ": " + words[:160]))

        on_desk = {"on": "desk", "at": [170, -20]}
        code, words = check(lambda s: s["people"][1].update(on_desk))
        say(code == 0, "someone can sit on a thing built into the room %s" % (words if code else ""))
        side_on = lambda x, **more: lambda s: s["people"][1].update(faces=270, show="profile", hands=[{"at": [x, 122, 90], "on": "mug"}], **more) or s["props"][1].update(at=[x, 117, 90], held=True)
        code, words = check(side_on(118))
        say(code == 1 and "76 cm from the shoulder" in words, "in profile, reach is measured from the side of the body, not its front")
        say(check(side_on(118, lean=10))[0] == 0, "  a stated lean of 10 cm makes the same reach possible")
        code, words = check(lambda s: s["props"][1].update(at=[120, 79.2, -20]))
        say(code == 1 and "partly inside the desk" in words, "a loose thing sunk 0.8 cm into the desk is caught")
        sitter = {"name": "x", "h": 170, "w": 40, "d": 24, "head": [15, 22], "at": [30, 30], "faces": 90, "pose": "sit"}
        lap = stage.lap_of(sitter, 45)
        say(lap["x"] == [30, 72.5] and abs(lap["y"][1] - 57.75) < 0.01 and lap["z"][0] < 30 < lap["z"][1], "a lap runs from the hip to the knee, on top of the thighs")
        code, words = check(lambda s: s["people"][1].update(on_desk, at=[215, -20]))
        say(code == 1 and "past the edge of the desk" in words, "sitting past the edge of it is caught")
        code, words = check(lambda s: None, "measure", tmp + "/plate.png", "mug.w=9999")
        say(code == 1 and "WRONG SIZE" in words, "a wrong drawn size is caught")
        code, words = check(lambda s: None, "measure", tmp + "/plate.png", "mugg.w=20")
        say(code == 1 and "can't use" in words, "a misspelt measurement is refused")
        cv2.imwrite(tmp + "/other.png", cv2.flip(plate, 1))
        code, words = check(lambda s: None, "measure", tmp + "/other.png", "mug.w=20")
        say(code == 2 and "Stopped" in words, "a picture from another camera is refused")
        code, _ = check(lambda s: None, "draw", tmp + "/drawn.png")
        say(code == 0 and os.path.isfile(tmp + "/drawn.png"), "a layout is drawn")
        code, words = check(lambda s: None, "compare", tmp + "/drawn.png", tmp + "/cmp.png")
        say(code == 0, "compare accepts a picture that follows the plan %s" % (words if code else ""))
        shoved = cv2.warpAffine(cv2.imread(tmp + "/drawn.png"), np.float32([[1, 0, 30], [0, 1, 0]]), (1600, 900))
        cv2.imwrite(tmp + "/shoved.png", shoved)
        say(check(lambda s: None, "compare", tmp + "/shoved.png", tmp + "/cmp.png")[0] == 1, "compare catches a room moved 30 px")

        code, _ = run("blockout", room_file, tmp + "/block.png")
        block = cv2.imread(tmp + "/block.png", 0)
        x, y, _ = stage.project(ROOM, [100, 40, 0])
        say(code == 0 and block[round(y), round(x)] == 150 and block[10, 10] == 96, "an unpainted room is drawn as grey boxes in the right place")

        cam, _ = stage.solve(room)
        off = {k: abs(cam[k] - CAM[k]) for k in CAM}
        say(max(off["x"], off["y"], off["z"]) < 5, "the camera is recovered from landmarks, within %.1f cm" % max(off["x"], off["y"], off["z"]))
        put(room_file, {k: v for k, v in room.items() if k != "camera"})
        code, words = check(lambda s: None)
        say(code == 1 and "stage solve" in words, "a room with no camera says how to get one")
        flat = copy.deepcopy(room)
        flat["landmarks"] = [["p%d" % i, [i * 30, 80 + i, 0], [i * 90, 400]] for i in range(6)]
        put(room_file, flat)
        code, words = run("solve", room_file)
        say(code == 1 and "two depths" in words, "landmarks at one depth are refused")
        wrong = copy.deepcopy(room)
        wrong["landmarks"][2][2][0] += 80
        put(room_file, wrong)
        say(run("room", room_file)[0] == 1 and "doesn't match its plate" in check(lambda s: None)[1], "a room that misses its plate stops the check")

        measure_style.ROOT, measure_style.GROUPS_FILE = tmp, tmp + "/groups.json"
        cv2.imwrite(tmp + "/assets/loc_a.png", plate)
        for name, text, want in [("no style file", None, "can't read"), ("a missing plate", '{"day": ["gone.png"]}', "gone.png"), ("an empty group", '{"day": []}', "empty")]:
            if text:
                with open(tmp + "/groups.json", "w") as f:
                    f.write(text)
            try:
                measure_style.groups()
                got = "accepted"
            except SystemExit as e:
                got = str(e.code)
            say(want in got, "style: %s is caught" % name)
        with open(tmp + "/groups.json", "w") as f:
            f.write('{"day": ["loc_a.png"]}')
        say(measure_style.groups() == {"day": ["loc_a.png"]}, "style: another story's groups are read")
    two = lambda a, b: stage.hand_sides({"at": [40, 0], "hands": [{"at": [a, 60, 50]}, {"at": [b, 60, 50]}]})
    say(two(30, 50) == [-1, 1] and two(50, 30) == [1, -1] and two(50, 60) == [-1, 1] and sorted(two(50, 50)) == [-1, 1], "drawing: two hands never hang from one shoulder")

    def lap_hand(up):
        s = copy.deepcopy(SCENE)
        p = s["people"][1]
        lap = stage.lap_of(p, stage.base_of(p, s, ROOM))
        p["hands"] = [{"at": [sum(lap["x"]) / 2, lap["y"][1] + up, sum(lap["z"]) / 2], "on": p["name"] + "'s lap"}]
        return " ".join(stage.check(s, ROOM, {})[0])
    say("lap" not in lap_hand(2), "a hand resting on your own lap is allowed")
    say("away from the" in lap_hand(25), "a hand floating above the lap is caught")
    print("%d failed" % fails)
    return int(bool(fails))


if __name__ == "__main__":
    sys.exit(main())
