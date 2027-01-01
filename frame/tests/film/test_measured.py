#!/usr/bin/env python3
"""Tests the numbers behind four tools on drawn shapes of known size: mark_plan, measure_style, and picture_check's people and painted rooms.

What the Mac's finder would see is given, so the sums can be tried on any computer and without anybody's picture.

  python3 tests/film/test_measured.py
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
import mark_plan
import measure_style as ms
import picture_check as pc
import stage

fails = 0
W, H = 1600, 900
ROOM = {"plate": "plate.png", "size": [W, H], "camera": {"x": 110, "y": 160, "z": 480, "f": 1500, "cx": 800, "horizon": 300}, "views": {"full": [0, 0, W, H]},
        "floor": {"x": [-60, 260], "z": [0, 300]}, "landmarks": [["a", [0, 0, 0], [0, 0]]] * 6,
        "fixed": {"desk": {"x": [0, 200], "y": [0, 80], "z": [-50, 0], "shade": 90}, "box": {"x": [20, 60], "y": [80, 110], "z": [-40, -10], "shade": 200},
                  "behind": {"x": [20, 60], "y": [0, 20], "z": [900, 950], "shade": 10}}}
SCENE = {"room": "lab", "people": [{"name": "ana", "h": 120, "w": 40, "d": 24, "head": [16, 22], "at": [40, 30], "faces": 0, "show": "face"},
                                   {"name": "bo", "h": 125, "w": 40, "d": 24, "head": [16, 22], "at": [190, 30], "faces": 0, "show": "face"}],
         "props": [{"name": "mug", "w": 12, "h": 14, "d": 12, "at": [120, 80, -20], "on": "desk"}]}


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%s  %s%s" % ("ok  " if ok else "FAIL", text, "\n" + str(more) if not ok else ""))


def run(f, *args):
    """What it returned, or why it stopped, and what it said."""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        try:
            end = f(*args)
        except SystemExit as e:
            end = str(e.code)
    return end, out.getvalue()


def put(path, d):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(d, f)


def mark_tests(d, plate):
    room, out = d + "/previz/rooms/lab.json", d + "/marked/new.png"
    end, text = run(mark_plan.main, [room, d + "/plate.png", out, "box"])
    got, what = cv2.imread(out), stage.seen_by(stage.load_room(room))[0]
    where = what == list(ROOM["fixed"]).index("box")
    say(not end and where.any() and ", 0 other pixels changed" in text, "mark_plan: the planned box is marked, and it says nothing else changed", text)
    say((got[~where] == plate[~where]).all(), "mark_plan: every other pixel really is as painted")
    say((np.ptp(got[where].astype(int), axis=1) == 0).all(), "mark_plan: what it marks is grey")
    x, y = (round(v) for v in stage.project(ROOM, [40, 95, -10])[:2])
    say(where[y, x], "mark_plan: and it's where the plan puts it")
    cv2.imwrite(d + "/small.png", plate[:450, :800])
    for name, args, want in (("a part the plan doesn't have", ["plate.png", "o.png", "sofa"], "doesn't have sofa"), ("a part this view doesn't show", ["plate.png", "o.png", "behind"], "doesn't show behind"),
                             ("a picture of another size", ["small.png", "o.png", "box"], "the picture is 800x450"), ("writing over the painting", ["plate.png", "plate.png", "box"], "over the picture itself"),
                             ("a picture that isn't there", ["gone.png", "o.png", "box"], "Can't open")):
        end, _ = run(mark_plan.main, [room] + [d + "/" + a for a in args[:2]] + args[2:])
        say(want in str(end), "mark_plan: %s is refused" % name, end)
    say((cv2.imread(d + "/plate.png") == plate).all(), "mark_plan: the painting is untouched")


def style_tests(d):
    flat = lambda *bgr: np.full((720, 1280, 3), bgr, np.uint8)
    pics = {"grey": flat(128, 128, 128), "red": flat(0, 0, 200), "warm": flat(90, 120, 160), "half": np.hstack([flat(0, 0, 0)[:, :640], flat(255, 255, 255)[:, :640]])}
    rough = np.clip(flat(128, 128, 128) + np.random.default_rng(1).normal(0, 20, (720, 1280, 1)), 0, 255).astype(np.uint8)
    pics["rough"] = rough
    for n, i in pics.items():
        cv2.imwrite("%s/assets/%s.png" % (d, n), i)
    m = {n: ms.measure("%s/assets/%s.png" % (d, n)) for n in pics}
    near = lambda a, b, by=0.3: abs(a - b) <= by
    say(near(m["grey"]["light"], 50.2) and near(m["grey"]["sat"], 0) and near(m["grey"]["contrast"], 0) and near(m["grey"]["warmth"], 0), "measure_style: plain grey is half light, with no colour or contrast", m["grey"])
    say(near(m["red"]["sat"], 100) and near(m["red"]["warmth"], 200) and near(m["red"]["light"], 0.2126 * 200 / 2.55), "measure_style: pure red is full colour, and warm", m["red"])
    say(near(m["half"]["contrast"], 100) and near(m["half"]["shadow"], 0) and near(m["half"]["highlight"], 100) and near(m["half"]["light"], 50, 0.5), "measure_style: half black, half white is full contrast", m["half"])
    say(m["rough"]["brush"] > 5 > 0.5 > m["grey"]["brush"], "measure_style: texture shows in 'brush'", (m["rough"]["brush"], m["grey"]["brush"]))
    say(ms.palette([d + "/assets/half.png"], 2).count("50%") == 2, "measure_style: the main colours are found with their shares", ms.palette([d + "/assets/half.png"], 2))
    ms.ROOT, ms.GROUPS_FILE, argv = d, d + "/groups.json", sys.argv
    put(ms.GROUPS_FILE, {"day": ["warm.png"]})
    try:
        for n, bad in (("warm", 0), ("red", 1)):
            sys.argv = ["measure_style", "%s/assets/%s.png" % (d, n), "--group", "day"]
            end, text = run(ms.main)
            say(end == bad and ("OUT" in text) == bool(bad), "measure_style: %s the group is %s" % (n, "out of range and fails" if bad else "in range and passes"), text)
        sys.argv = ["measure_style"]
        say("| day | `warm.png` |" in run(ms.main)[1], "measure_style: the table lists each plate")
    finally:
        sys.argv = argv


def body(top, chin, foot, x, hand, hip, width=120):
    """One standing figure as the finder would report it, with every length known. Returns (mask, face, joints, hand)."""
    m = np.zeros((H, W), bool)
    m[top:foot + 1, x - width // 2:x + width // 2] = True
    half = (chin - top) / 2
    face = {"box": [x - 30, top + half * 0.6, 60, half * 1.3], "chin": [x, chin]}
    joints = {"neck_1_joint": [x, chin + 10], "left_eye_joint": [x - 10, top + half], "right_eye_joint": [x + 10, top + half], "left_upLeg_joint": [x - 20, foot - hip], "right_upLeg_joint": [x + 20, foot - hip]}
    steps = dict(zip(("VNHLKWRI", "VNHLKMMCP", "VNHLKMPIP", "VNHLKMDIP", "VNHLKMTIP"), ([x, chin + 150 + hand * i / 4] for i in range(5))))
    return m, face, joints, steps


def people_tests(d):
    blank = np.full((H, W, 3), 120, np.uint8)
    given = {}

    def look(what, path):
        bodies = given[os.path.basename(path)]
        return {"faces": [b[1] for b in bodies], "bodies": [b[2] for b in bodies], "hands": [b[3] for b in bodies]}, [b[0] for b in bodies]

    def show(name, *bodies):
        given[name] = bodies
        cv2.imwrite(os.path.join(d, name), blank)
        return os.path.join(d, name)
    real, pc.look = pc.look, look
    try:
        # 800 high with a head of 100: eight heads tall. A hand of 80 is 10% of the height, hips at 400 are 50%.
        good = show("good.png", body(50, 150, 850, 400, 80, 400))
        got = pc.proportions(good)
        say(all(abs(got[k] - v) < 0.1 for k, v in (("heads", 8), ("skulls", 8), ("hand", 10), ("hip", 50))), "people: a figure of known size is measured right", got)
        end, text = run(pc.main, ["people", good, "--adult", "--like", good])
        say(end == 0 and "MISS" not in text, "people: an adult against itself passes", text)
        for name, b, want in (("a big head", body(50, 200, 850, 400, 80, 400), ("MISS    adult: 5.3 heads tall", "MISS    head is +50% in size")), ("a big hand", body(50, 150, 850, 400, 120, 400), ("MISS    adult: longest hand 15.0%", "MISS    hand length differs by +5.0")),
                              ("short legs", body(50, 150, 850, 400, 80, 320), ("MISS    hip height differs by -10.0",))):
            end, text = run(pc.main, ["people", show("bad.png", b), "--adult", "--like", good])
            say(end == len(want) and all(w in text for w in want), "people: %s is caught, and nothing else is" % name, text)
        for name, bodies in (("two people", (body(50, 150, 850, 400, 80, 400), body(50, 150, 850, 1100, 80, 400))), ("someone cut off at the feet", (body(50, 150, 899, 400, 80, 400),)), ("nobody", ())):
            end, text = run(pc.main, ["people", show("odd.png", *bodies), "--adult"])
            say(end == 1 and "UNSURE" in text, "people: %s can't be measured, and isn't a pass" % name, text)

        put(d + "/scene.json", SCENE)
        scene, room = stage.load_scene(d + "/scene.json")
        want = stage.sizes(scene, room)

        def planned(name, right=0, big=1.0):
            w = want[name]
            top = int(w["crown.y"])
            return body(top, int(top + w["head.h"] * big), min(H - 1, int(top + w["head.h"] * 5)), int(w["middle.x"] + right), 60, 200)
        check = lambda *b: run(pc.main, ["people", show("s.png", *b), "--scene", d + "/scene.json"])
        end, text = check(planned("ana"), planned("bo"))
        say(end == 0 and text.count("1.0") >= 2, "people: two people where the plan has them pass", text)
        end, text = check(planned("ana"), planned("bo", right=-150))
        say(end == 1 and "MISS    bo: head is" in text and "left of the plan" in text, "people: one standing too far left is caught, by name", text)
        end, text = check(planned("ana", big=1.6), planned("bo"))
        say(end == 1 and "MISS    ana: head is 1." in text, "people: a head too big for its place is caught, by name", text)
        end, text = check(planned("ana"))
        say(end == 1 and "UNSURE  1 people found, 2 planned" in text, "people: one missing means nobody is measured, never a pass", text)
        end, text = check(planned("ana"), planned("bo"), body(300, 340, 500, 1400, 20, 60))
        say("MISS    3 people found, 2 planned" in text, "people: an extra person is caught", text)
    finally:
        pc.look = real


def plate_tests(d, plate):
    """A room already painted: has it moved, and is the loose mug the planned size?"""
    put(d + "/scene.json", dict(SCENE, people=[]))
    scene, room = stage.load_scene(d + "/scene.json")
    w, pink = stage.sizes(scene, room)["mug"], (255, 0, 255)

    def look(what, path):
        img = cv2.imread(path).astype(int)
        m = (img[..., 0] > 180) & (img[..., 1] < 70) & (img[..., 2] > 180)
        return {}, [m] if what == "object" and m.any() else []

    def check(size=1.0, slide=0, mug=True):
        img = cv2.warpAffine(plate, np.float32([[1, 0, slide], [0, 1, 0]]), (W, H), borderMode=cv2.BORDER_REFLECT)
        if mug:
            x, bottom = w["middle.x"], w["top.y"] + w["h"]
            cv2.rectangle(img, (round(x - w["w"] * size / 2), round(bottom - w["h"] * size)), (round(x + w["w"] * size / 2), round(bottom)), pink, -1)
        cv2.imwrite(d + "/p.png", img)
        return run(pc.main, ["room", d + "/p.png", "--scene", d + "/scene.json", "--out", d + "/marked.png"])
    real, pc.look = pc.look, look
    try:
        end, text = check()
        say(end == 0 and "0 of " in text and "ok      mug: about 1.0" in text, "painted room: unmoved, with a mug of the planned size, passes", text)
        say(os.path.isfile(d + "/marked.png"), "painted room: the marked picture is written")
        end, text = check(size=1.5)
        say("MISS    mug: about 1.5" in text, "painted room: a mug half as wide again is caught", text)
        end, text = check(mug=False)
        say(end == 1 and "UNSURE  mug" in text, "painted room: a missing mug is UNSURE, never a pass", text)
        end, text = check(slide=30)
        say("MISS" in text and "parts of the room" in text, "painted room: a room that slid 30 px is caught", text)
        end, text = run(pc.main, ["room", d + "/plate.png", "--room", d + "/previz/rooms/lab.json"])
        say(end == 0 and "mug" not in text, "painted room: with no scene, only the room is judged", text)
    finally:
        pc.look = real


with tempfile.TemporaryDirectory() as tmp:
    tmp = os.path.realpath(tmp)
    stage.ROOT = pc.ROOT = tmp
    os.makedirs(tmp + "/assets")
    painted = cv2.resize(np.random.default_rng(1).integers(40, 220, (45, 80, 3), np.uint8), (W, H), interpolation=cv2.INTER_CUBIC)
    cv2.imwrite(tmp + "/plate.png", painted)
    put(tmp + "/previz/rooms/lab.json", ROOM)
    mark_tests(tmp, painted)
    style_tests(tmp)
    people_tests(tmp)
    plate_tests(tmp, painted)
print("%d failed" % fails)
sys.exit(bool(fails))
