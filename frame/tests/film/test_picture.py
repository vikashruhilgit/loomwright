#!/usr/bin/env python3
"""Tests picture_check.py. The room and reference tests use an invented room and project, so no story can break them.
The people tests need one painted full figure, and make wrong versions of it by stretching.

  python3 tests/film/test_picture.py [FIGURE.png]
"""
import contextlib
import hashlib
import io
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import cv2
import numpy as np
import picture_check as pc
import stage

ONLY = sys.argv[sys.argv.index("--part") + 1] if "--part" in sys.argv else None
FIGURE = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] != "--part" else os.environ.get("FRAME_TEST_FIGURE", "")     # a painted adult, head to foot. None is kept here
fails = 0
rng = np.random.default_rng(3)


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def run(*args):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        bad = pc.main([str(x) for x in args])
    return bad, buf.getvalue()


def row(text, name):
    return next((t for t in text.split("\n") if name + ":" in t), "")


def paint(img):
    """Turns a grey layout into something like a painting: new colours, brush texture, softer edges."""
    lut = rng.integers(30, 220, (256, 3), np.uint8)
    grey = img[..., 0]
    keep = np.unique(grey)
    for i, v in enumerate(keep):                                  # neighbours in grey must stay different in colour
        lut[v] = [(40 + 67 * i) % 200 + 20, (90 + 113 * i) % 200 + 20, (150 + 41 * i) % 200 + 20]
    out = lut[grey].astype(np.float32)
    rough = cv2.resize(rng.normal(0, 14, (grey.shape[0] // 6 + 1, grey.shape[1] // 14 + 1)).astype(np.float32), grey.shape[::-1], interpolation=cv2.INTER_CUBIC)
    return np.clip(cv2.GaussianBlur(out, (0, 0), 1.5) + rough[..., None], 0, 255).astype(np.uint8)


ROOM = {"plate": "previz/layouts/lab_blockout.png", "size": [1600, 900], "views": {"full": [0, 0, 1600, 900]},
        "camera": {"x": 150, "y": 130, "z": 420, "f": 1300, "cx": 800, "horizon": 420}, "floor": {"x": [0, 300], "z": [0, 300]},
        "fixed": {"wall": {"x": [-400, 700], "y": [0, 300], "z": [-10, 0], "shade": 140},
                  "hatch": {"x": [90, 210], "y": [130, 200], "z": [0, 1], "shade": 50},
                  "bench": {"x": [40, 260], "y": [0, 80], "z": [0, 60], "shade": 190},
                  "locker": {"x": [270, 310], "y": [0, 210], "z": [0, 50], "shade": 90}},
        "landmarks": [["a", [0, 0, 0], [0, 0]]] * 6}


def room_tests(d):
    def files(room, name):
        p, o = os.path.join(d, name + ".json"), os.path.join(d, name + ".png")
        with open(p, "w") as f:
            json.dump(room, f)
        stage.blockout(room, o)
        return p, o
    plan, grey = files(ROOM, "lab")
    pc.ROOT = d
    os.makedirs(os.path.join(d, "previz", "layouts"), exist_ok=True)
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey))
    bad, text = run("room", grey, "--room", plan)
    say(bad == 0, "the layout itself passes" + ("" if not bad else "\n" + text))
    p = os.path.join(d, "p.png")
    cv2.imwrite(p, paint(cv2.imread(grey)))
    bad, text = run("room", p, "--room", plan)
    say(bad == 0, "a faithful painting of it passes" + ("" if not bad else "\n" + text))
    for name, key, axis, lo, hi in (("hatch", "wide", "x", 80, 220), ("bench", "high", "y", 0, 90), ("locker", "side", "x", 280, 320)):
        wrong = json.loads(json.dumps(ROOM))
        wrong["fixed"][name][axis] = [lo, hi]
        cv2.imwrite(p, paint(cv2.imread(files(wrong, "wrong")[1])))
        bad, text = run("room", p, "--room", plan)
        others = [n for n in ("hatch", "bench", "locker") if n != name and row(text, n).startswith("MISS")]
        say(row(text, name).startswith("MISS"), "%s painted at the wrong %s is caught: %s" % (name, key, row(text, name)[8:90]))
        say(not others, "  and nothing else is blamed%s" % (": " + ", ".join(others) if others else ""))
        if name == "hatch":
            cm = float(row(text, name).split("; ")[1].split(" cm")[0]) if " cm wide" in text else 0
            say(abs(cm - 140) <= 2, "  its painted width, 140 cm, reads as %.0f" % cm)
    small = json.loads(json.dumps(ROOM))                          # a small thing left out, and two posts painted either side of its place
    small["fixed"]["tin"] = {"x": [-60, -44], "y": [150, 174], "z": [0, 2], "shade": 210}
    plan1, grey1 = files(small, "small")
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey1))
    wrong = json.loads(json.dumps(ROOM))
    wrong["fixed"].update(post={"x": [-84, -80], "y": [140, 184], "z": [0, 2], "shade": 210}, post2={"x": [-24, -20], "y": [140, 184], "z": [0, 2], "shade": 210})
    cv2.imwrite(p, paint(cv2.imread(files(wrong, "posts")[1])))
    text = row(run("room", p, "--room", plan1)[1], "tin")
    say(text.startswith("MISS") and "can't tell its size" in text and " cm " not in text, "lines that belong to something else never become a small thing's size: " + text)
    wrong = json.loads(json.dumps(ROOM))                          # the same small thing painted twice as large, with a pattern on it where its own sides should be
    wrong["fixed"].update(tin={"x": [-68, -36], "y": [150, 198], "z": [0, 2], "shade": 210}, label={"x": [-58, -46], "y": [152, 172], "z": [2, 3], "shade": 60})
    cv2.imwrite(p, paint(cv2.imread(files(wrong, "label")[1])))
    text = row(run("room", p, "--room", plan1)[1], "tin")
    say("tin" in text and " cm " not in text.split("off:")[0], "nor does a pattern painted on it: " + text)
    large = json.loads(json.dumps(ROOM))                          # wide enough to measure, but left out, with two posts more than half its width away
    large["fixed"]["crate"] = {"x": [-80, -40], "y": [140, 180], "z": [0, 2], "shade": 210}
    plan4, grey4 = files(large, "large")
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey4))
    say((-40 - -80) * 1300 / 418 > pc.REACH, "  (the crate is too large to be refused for being small)")
    wrong = json.loads(json.dumps(ROOM))
    wrong["fixed"].update(post={"x": [-106, -102], "y": [130, 190], "z": [0, 2], "shade": 210}, post2={"x": [-18, -14], "y": [130, 190], "z": [0, 2], "shade": 210})
    for name, img, sure in (("painted where it should be", grey4, True), ("left out between two posts", files(wrong, "far")[1], False)):
        cv2.imwrite(p, paint(cv2.imread(img)))
        text = row(run("room", p, "--room", plan4)[1], "crate")
        say((" cm wide" in text) == sure and ("can't tell its size" in text) != sure, "a large thing, %s, %s: %s" % (name, "gets its size" if sure else "gets none", text))
    vented = json.loads(json.dumps(ROOM))
    vented["fixed"]["vent"] = {"x": [-90, -50], "y": [130, 200], "z": [0, 1], "shade": 50}
    plan2, grey2 = files(vented, "vented")
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey2))
    clean = paint(cv2.imread(grey2))
    boards = clean.copy()                                         # thin grooves between wall boards, which any painting may add
    for x in range(20, 1600, 90):
        cv2.line(boards, (x, 0), (x, 500), tuple(int(v) * 0.75 for v in clean[40, 300]), 3, cv2.LINE_AA)
    for name, img in (("clean", clean), ("with boards on the wall", boards)):
        cv2.imwrite(p, img)
        text = run("room", p, "--room", plan2)[1]
        say("no long line the plan doesn't have" in text and row(text, "vent").startswith("ok"), "a painting %s has nothing invented%s" % (name, "" if "no long line" in text else "\n" + text))
    for name, box, hides in (("a side wall that hides the vent", {"x": [-400, -30], "y": [0, 300], "z": [0, 120], "shade": 165}, True),
                             ("a tall cupboard", {"x": [-20, 35], "y": [0, 215], "z": [0, 30], "shade": 40}, False),
                             ("a beam across the wall", {"x": [-400, 700], "y": [226, 240], "z": [0, 5], "shade": 60}, False)):
        wrong = json.loads(json.dumps(vented))
        wrong["fixed"]["extra"] = box
        cv2.imwrite(p, paint(cv2.imread(files(wrong, "extra")[1])))
        text = run("room", p, "--room", plan2)[1]
        say("not in the plan: a long line" in text, "%s, not in the plan, is caught%s" % (name, "" if "not in the plan:" in text else "\n" + text))
        if hides:
            say(row(text, "vent").startswith("MISS"), "  and the vent behind it doesn't pass: " + row(text, "vent"))
    armed = json.loads(json.dumps(ROOM))                          # an arm and its post at the bench's corner, planned and then left out
    armed["fixed"]["bench_arm"] = {"x": [40, 100], "y": [108, 114], "z": [55, 60], "shade": 230}
    armed["fixed"]["bench_post"] = {"x": [40, 47], "y": [80, 108], "z": [55, 60], "shade": 215}
    plan3, grey3 = files(armed, "armed")
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey3))
    for name, src, there in (("painted", grey3, True), ("left out", grey, False)):
        cv2.imwrite(p, paint(cv2.imread(src)))
        text = run("room", p, "--room", plan3)[1]
        for part in ("bench_arm", "bench_post"):
            say(row(text, part).startswith("ok") == there, "%s, %s, %s: %s" % (part, name, "passes" if there else "never passes", row(text, part)[:100]))
    cv2.imwrite(os.path.join(d, ROOM["plate"]), cv2.imread(grey))
    cv2.imwrite(p, np.full((900, 1600, 3), 120, np.uint8))
    bad, text = run("room", p, "--room", plan)
    say(bad > 0 and "UNSURE" in text and "ok " not in text, "a blank picture is UNSURE, never a pass")
    cv2.imwrite(p, np.full((900, 900, 3), 120, np.uint8))
    say(run("room", p, "--room", plan)[0] == 1, "a picture of the wrong shape is a miss")


def refs_tests(d):
    pc.ROOT = d
    for p in ("assets", "episodes", "previz/layouts"):
        os.makedirs(os.path.join(d, p), exist_ok=True)
    pic = lambda n, s=(1008, 1792): cv2.imwrite(os.path.join(d, n), rng.integers(0, 255, s + (3,), np.uint8))
    for n in ("good", "other", "nope", "edited"):
        pic("assets/%s.png" % n)
    pic("assets/tiny.png", (300, 500))
    pic("previz/layouts/orphan.png")
    tag = lambda n: hashlib.sha256(open(os.path.join(d, n), "rb").read()).hexdigest()
    os.makedirs(os.path.join(d, "stories/x"))
    with open(os.path.join(d, "stories/x/approvals.json"), "w") as f:
        json.dump({n: {"files": {n: tag(n)}} for n in ("assets/good.png", "assets/other.png", "assets/edited.png", "assets/tiny.png")}, f)
    with open(os.path.join(d, "stories/x/shots.json"), "w") as f:
        json.dump({"1": {"takes": [{"file": "assets/nope.png", "result": "rejected"}]}}, f)
    pic("assets/edited.png")
    sheet = os.path.join(d, "episodes", "s.md")

    def refs(prompt, *files, frames=None):
        with open(sheet, "w") as f:
            f.write("# S\n\n" + "".join("Frame: %s\n" % x for x in (frames or files)) + "Makes: assets/new.png\n\n## Prompt\n" + prompt + "\n")
        return run("refs", sheet, "--attach", *files)
    A, B = "assets/good.png", "assets/other.png"
    say(refs("Image 1 is the room. Image 2 is Ana.", A, B)[0] == 0, "two approved pictures, both named, pass")
    for text, args, kw in (
            ("a rejected picture", ("Image 1.", "assets/nope.png"), {}), ("a missing picture", ("Image 1.", "assets/gone.png"), {}),
            ("a picture changed since it was approved", ("Image 1.", "assets/edited.png"), {}), ("a tiny picture", ("Image 1.", "assets/tiny.png"), {}),
            ("the same picture twice", ("Image 1. Image 2.", A, A), {}), ("a prompt naming a picture that isn't attached", ("Image 1. Image 2.", A), {}),
            ("a picture the prompt never mentions", ("Image 1.", A, B), {}), ("a picture the sheet doesn't list", ("Image 1.", A), {"frames": [B]}),
            ("a layout no plan draws", ("Image 1.", "previz/layouts/orphan.png"), {})):
        say(refs(*args, **kw)[0] >= 1, text + " is caught")


def people_tests(d):
    if not os.path.exists(FIGURE):
        return print("skip  the people part: no picture of a painted figure. Set FRAME_TEST_FIGURE to one")
    img = cv2.imread(FIGURE)
    me = pc.proportions(FIGURE)
    say(me is not None, "a painted figure is found and measured")
    chin = int(next(p for p in pc.find_people(FIGURE) if "chin" in p)["chin"]) + 12
    squat = np.vstack([img[:chin], cv2.resize(img[chin:], (img.shape[1], int((img.shape[0] - chin) * 0.72)))])
    pic = {"same": img, "smaller": cv2.resize(img, None, fx=0.6, fy=0.6, interpolation=cv2.INTER_AREA), "flipped": img[:, ::-1],
           "squat": squat, "cropped": img[:int(img.shape[0] * 0.8)], "two": np.hstack([img, img]), "empty": np.full_like(img, 150)}
    for n, i in pic.items():
        cv2.imwrite(os.path.join(d, n + ".png"), i)
    with ThreadPoolExecutor(4) as pool:
        got = dict(zip(pic, pool.map(lambda n: pc.proportions(os.path.join(d, n + ".png")), pic)))
    real = pc.proportions
    pc.proportions = lambda path: me if path == FIGURE else got[os.path.basename(path)[:-4]]
    for n in ("same", "smaller", "flipped"):
        bad, text = run("people", os.path.join(d, n + ".png"), "--like", FIGURE, "--adult")
        say(bad == 0, "the same figure, %s, passes%s" % (n, "" if not bad else "\n" + text))
    bad, text = run("people", os.path.join(d, "squat.png"), "--like", FIGURE, "--adult")
    say(text.count("MISS    head") == 1 and "MISS    adult: " in text, "a body too short for its head is caught both ways")
    for n in ("cropped", "two", "empty"):
        bad, text = run("people", os.path.join(d, n + ".png"), "--adult")
        say(bad >= 1 and "UNSURE" in text, "%s: UNSURE, never a pass" % n)
    pc.proportions = real


def prop_tests(d):
    """A cup standing clear on a table, drawn at the planned size and too big."""
    want = {"w": 120, "h": 90, "top.y": 400, "middle.x": 800}
    for size, ok in ((1.0, True), (1.4, False)):
        img = np.full((900, 1600, 3), (70, 95, 120), np.uint8)
        img[470:] = (60, 80, 140)
        w, h = int(60 * size), int(90 * size)
        cup = np.array([[800 - w, 490 - h], [800 + w, 490 - h], [800 + int(w * .6), 490], [800 - int(w * .6), 490]])
        cv2.fillPoly(img, [cup], (235, 240, 245), cv2.LINE_AA)
        cv2.ellipse(img, (800, 490 - h), (w, int(w * .22)), 0, 0, 360, (150, 170, 190), -1, cv2.LINE_AA)
        rough = cv2.resize(rng.normal(0, 8, (150, 120)).astype(np.float32), (1600, 900), interpolation=cv2.INTER_CUBIC)
        got = pc.prop_width(np.clip(img + rough[..., None], 0, 255).astype(np.uint8), want, d)
        say(got and abs(got / (120 * size) - 1) < 0.1 and (abs(got / 120 - 1) <= pc.PROP_OFF) == ok,
            "a clear-standing cup drawn %.1f times the plan reads %s" % (size, got and "%.2f" % (got / 120)))
        # The same cup with a thin stream poured into it and a hand over its rim, which is cut away as part of a person.
        cv2.line(img, (800, 100), (800, 490 - h), (40, 90, 170), 9, cv2.LINE_AA)
        person = np.zeros((900, 1600), bool)
        cv2.ellipse(img, (800 - w - 25, 490 - h - 5), (60, 26), 0, 0, 360, (120, 160, 215), -1, cv2.LINE_AA)
        person[490 - h - 32:490 - h + 22, 800 - w - 86:800 - w + 8] = True
        got = pc.prop_width(np.clip(img + rough[..., None], 0, 255).astype(np.uint8), want, d, person)
        say(got and (abs(got / 120 - 1) <= pc.PROP_OFF) == ok and abs(got / (120 * size) - 1) < 0.12,
            "  poured into and held, it reads %s" % (got and "%.2f" % (got / 120)))
    empty = np.full((900, 1600, 3), (70, 95, 120), np.uint8)
    say(pc.prop_width(empty, want, d) is None, "a missing cup is never measured")


def hand_tests(d):
    """A painted figure shows both hands. Mirroring the picture must swap them, and a wrong expectation must be caught."""
    if not os.path.exists(FIGURE):
        return print("skip  the people part: no picture of a painted figure. Set FRAME_TEST_FIGURE to one")
    flip = os.path.join(d, "flip.png")
    cv2.imwrite(flip, cv2.imread(FIGURE)[:, ::-1])
    blank = os.path.join(d, "blank.png")
    cv2.imwrite(blank, np.full((900, 900, 3), 150, np.uint8))
    with ThreadPoolExecutor(3) as pool:
        got = dict(zip((FIGURE, flip, blank), pool.map(pc.find_hands, (FIGURE, flip, blank))))
    sides = [h["side"] for h in got[FIGURE]]
    say(sorted(str(x) for x in sides) == ["left", "right"], "a figure with both hands showing has one left and one right: %s" % sides)
    say([h["side"] for h in got[flip]] == sides, "  mirrored, the hands change places and sides, so the order reads the same")
    real, pc.find_hands = pc.find_hands, lambda path: got[path]
    say(run("hands", FIGURE, "--expect", ",".join(map(str, sides)))[0] == 0, "  the right expectation passes")
    say(run("hands", FIGURE, "--expect", ",".join(map(str, sides[::-1])))[0] == 2, "  the wrong one is caught on both hands")
    say(run("hands", FIGURE, "--expect", "left")[0] == 1, "  an unexpected number of hands isn't a pass")
    bad, text = run("hands", blank, "--expect", "left")
    say(bad == 1 and "UNSURE" in text, "no hand where one is expected: UNSURE, never a pass")
    unsure = [{"side": None, "votes": {"left": 9, "right": 11}, "at": np.array([5, 5]), "r": 9}]
    pc.find_hands = lambda path: unsure
    say(run("hands", FIGURE, "--expect", "right")[0] == 1, "a split vote is UNSURE, even when it leans the expected way")
    pc.find_hands = real


def writing_tests(d):
    p = os.path.join(d, "w.png")

    def write(text, at):
        img = np.full((900, 1600, 3), (70, 95, 120), np.uint8)
        cv2.putText(img, text, at, cv2.FONT_HERSHEY_SIMPLEX, 1.6, (240, 240, 240), 4, cv2.LINE_AA)
        cv2.imwrite(p, img)
    write("PLATFORM 9", (500, 300))
    say(run("writing", p)[0] == 1, "stray writing is caught")
    say(run("writing", p, "--allow", "platform 9")[0] == 0, "  unless it's meant to be there")
    write("Grok", (1420, 870))
    say(run("writing", p)[0] == 0, "Grok's logo in its corner is let through")
    write("", (0, 0))
    say(run("writing", p)[0] == 0, "a picture with no writing passes")


parts = {"room": room_tests, "refs": refs_tests, "prop": prop_tests, "people": people_tests, "hand": hand_tests, "writing": writing_tests}
if ONLY:
    with tempfile.TemporaryDirectory() as tmp:
        parts[ONLY](os.path.realpath(tmp))
    sys.exit(1 if fails else 0)
if sys.platform != "darwin":                                      # these need the Mac's own people, hand and text finders
    for n in ("prop", "people", "hand", "writing"):
        del parts[n]
        print("skip  the %s part: Mac only" % n)
else:
    pc.finder()                                                   # built once, before the parts run side by side
jobs = [subprocess.Popen([sys.executable, "-B", os.path.abspath(__file__), FIGURE, "--part", n], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for n in parts]
for n, job in zip(parts, jobs):
    text = job.communicate()[0]
    print(text, end="")
    fails += max(text.count("FAIL"), 1 if job.returncode else 0)
print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
