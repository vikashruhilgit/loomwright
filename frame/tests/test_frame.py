#!/usr/bin/env python3
"""Every rule Frame relies on, tried on pictures and clips drawn here. Nothing is sent or downloaded."""
import contextlib
import io
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from importlib.machinery import SourceFileLoader

import cv2
import numpy as np

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(HERE, "lib"))
sys.dont_write_bytecode = True
frame = SourceFileLoader("frame_cli", os.path.join(HERE, "bin", "frame")).load_module()
import clips
import job
import pics
fails = 0


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%-5s %s%s" % ("ok" if ok else "FAIL", text, "" if ok else "\n" + str(more)))


def go(*a):
    o = io.StringIO()
    with contextlib.redirect_stdout(o), contextlib.redirect_stderr(o):
        try:
            code = frame.main([str(x) for x in a])
        except SystemExit as e:
            code = e.code
    return code, o.getvalue()


def told(*a):
    """What a program gets: the exit code, and the one object on the normal output."""
    o = io.StringIO()
    with contextlib.redirect_stdout(o), contextlib.redirect_stderr(io.StringIO()):
        code = frame.main([str(x) for x in a])
    return code, json.loads(o.getvalue())


def scene(seed=3, w=1280, h=720):
    r = np.random.default_rng(seed)
    img = cv2.resize(r.integers(60, 190, (18, 32, 3), np.uint8), (w, h), interpolation=cv2.INTER_CUBIC)
    for _ in range(60):
        x, y = int(r.integers(0, w)), int(r.integers(0, h))
        cv2.circle(img, (x, y), int(r.integers(5, 22)), tuple(int(v) for v in r.integers(30, 230, 3)), -1, cv2.LINE_AA)
    return img


def film(path, seq, fps=24):
    clips.save_mp4(seq, fps, path)


def means_yes(t):
    try:
        job.yes(t)
        return True
    except job.Stop:
        return False


yeses = ["yes", "Yes, that's the one. I don't mind the flat bottom", "No problem, go ahead", "not bad, go for it", "looks wonderful, don't change a thing", "haan theek hai", "okay", "yes, use v3"]
noes = ["", "is this okay?", "ok so what does assumed mean?", "yes but make the tub green", "I guess the assistant thinks it is fine", "no", "I don't like it", "hmm", "the blue one is wrong", "yes if you fix the hand"]
say(all(map(means_yes, yeses)), "a real yes is understood", [t for t in yeses if not means_yes(t)])
say(not any(map(means_yes, noes)), "a question, a condition or silence isn't a yes", [t for t in noes if means_yes(t)])
with tempfile.TemporaryDirectory() as d:
    os.chdir(d)
    # ---- the list
    say(go("next")[0] == 1, "with no request, it says so")
    c, t = go("new", "mug", "photo", "--words", "a red mug on a table")
    say(c == 0 and "DO THIS" in t and "shape is missing" in t, "a new request asks for the list first", t)
    say(go("new", "mug", "photo", "--words", "again")[0] == 1, "it never overwrites a request")
    say(go("new", "../x", "photo", "--words", "x")[0] == 1, "a name can't leave the folder")
    p = "frame-work/mug/request.json"

    def put(**k):
        a = json.load(open(p))
        a.update(k)
        json.dump(a, open(p, "w"))
    put(shape="16:9", use="a desktop picture", style="photo", must=["The mug is red", "The table is wooden", "It looks nice"], never=["Writing or letters"], assumed=["Morning light"])
    say("nobody can check 'nice'" in go("next")[1], "a word nobody can check is refused")
    put(must=["The mug is red", "The table is wooden"])
    say("ASK THE PERSON" in go("next")[1], "then the person has to agree")
    say(go("add", "mug", "x.png")[0] == 1, "nothing can be added before they agree")
    say(go("agree", "mug", "--words", "no, blue")[0] == 1 and go("agree", "mug", "--words", "")[0] == 1, "a no, or silence, isn't a yes")
    say(go("agree", "mug", "--words", "yes that's right")[0] == 0, "a yes is kept")
    put(must=["The mug is red", "The table is wooden", "One spoon lies beside the mug"])
    say("ASK THE PERSON" in go("next")[1], "changing the list needs a new yes")
    go("agree", "mug", "--words", "yes")
    # ---- the prompt
    with open("frame-work/mug/prompt-still.txt", "w") as f:
        f.write("A red mug stands on a wooden table beside a window. Soft morning light comes from the left. No people. Close view at table height.")
    c, t = go("prompt", "mug")
    say(c == 1 and "spoon" in t and "'no'" in t, "a forgotten thing and a 'no' in the prompt are both found", t)
    with open("frame-work/mug/prompt-still.txt", "w") as f:
        f.write("A red mug stands on a wooden table beside a window, and one spoon lies beside the mug. Soft morning light comes from the left. Close view at table height.")
    say(go("prompt", "mug")[0] == 0 and "Ask before sending" in go("next")[1], "then it asks before anything is sent")
    # ---- versions
    a, b = scene(1), scene(2)
    cv2.imwrite("a.png", a), cv2.imwrite("b.png", b), cv2.imwrite("tall.png", a[:, :400])
    go("add", "mug", "a.png"), go("add", "mug", "b.png")
    say(go("add", "mug", "a.png")[0] == 1, "the same file twice is refused")
    say("not 16:9" in go("add", "mug", "tall.png")[1], "the wrong shape is noticed")
    go("reject", "mug", "v3", "--why", "wrong shape")
    say(go("approve", "mug", "v1", "--words", "yes")[0] == 1, "nobody can approve what nobody has looked at")
    c, t = go("brief", "mug")
    say("a.png" not in t and "v1: " in t and "v2: " in t and "v3: " not in t and "NOT there: Writing" in t, "the viewer's sheet has every live version and no favourite", t)
    c, t = go("brief", "mug", "--json")
    b = json.loads(t)
    say(c == 0 and [x["id"] for x in b["versions"]] == ["v1", "v2"] and all(x["view"] == x["file"] and x["scale"] == 1 and len(x["sha"]) == 64 for x in b["versions"]), "a program gets the same brief, and a picture that fits goes as it is", t)
    say("v1: picture 1 of 2" in b["text"] and os.getcwd() not in t and "NOT there: Writing" in b["text"], "its words name no file, because the pictures go along with them", b["text"])
    rng = np.random.default_rng(1)
    busy = rng.integers(0, 255, (2304, 4096, 3), np.uint8)
    cv2.imwrite("huge.png", busy), cv2.imwrite("heavy.png", busy[:1080, :1920]), cv2.imwrite("plain.bmp", a), cv2.imwrite("thin.png", busy[:1, :3000])
    for f, size, k in (("huge.png", (1125, 2000), .4883), ("heavy.png", (1080, 1920), 1), ("plain.bmp", a.shape[:2], 1), ("thin.png", (1, 2000), .6667)):
        r = pics.for_viewer(f, f[:-4] + "-view")
        say(r["view"] != f and r["view"].endswith((".png", ".jpg")) and os.path.getsize(r["view"]) <= pics.HEAVIEST and cv2.imread(r["view"]).shape[:2] == size == (r["view_height"], r["view_width"]) and r["scale"] == k,
            "a viewer can open a copy of %s" % f, (r, os.path.getsize(r["view"])))
    whole = pics.HEAVIEST
    pics.HEAVIEST = 300_000
    r = pics.for_viewer("heavy.png", "lighter-view")
    say(os.path.getsize(r["view"]) <= 300_000 and r["view_width"] < 1920 and r["scale"] < 1, "a copy that is still too heavy is made smaller again", r)
    pics.HEAVIEST = 10
    try:
        r = pics.for_viewer("heavy.png", "never-view")
    except job.Stop as e:
        r = str(e)
    pics.HEAVIEST = whole
    say("small enough" in str(r) and not [f for f in os.listdir(".") if f.startswith("never-view")], "if none is small enough it says so, and leaves no copy", r)
    say(pics.smaller("401,201,100,51", .5) == "200,100,51,26", "a replaced part is pointed at in the copy's own pixels", pics.smaller("401,201,100,51", .5))
    y = ["yes", "seen"]
    good = {"m1": ["yes", "it is red"], "m2": y, "m3": y, "n1": y, "extra": []}
    poor = dict(good, m3=["no", "no spoon"], extra=["a doubled handle"])

    def answer(x):
        json.dump(x, open("ans.json", "w"))
        return go("judge", "mug", "ans.json")
    say(answer({"v1": {"m1": y, "extra": []}})[0] == 1, "a half answer is refused")
    say(answer({"v1": poor, "v2": dict(poor, m1=["unsure", "dark"])})[0] == 0, "a full answer is kept")
    c, t = go("next", "mug")
    say("Closest: v1: 3 of 4 right, 1 odd" in t and "missing: One spoon" in t and "--even-so" in t, "the closest one is named, with what's missing", t)
    say(go("sheet", "mug")[0] == 0 and cv2.imread("frame-work/mug/compare-still.png") is not None, "the side-by-side sheet is made")
    say(go("approve", "mug", "v1", "--words", "yes")[0] == 1, "known faults have to be accepted openly")
    # ---- fixing one thing
    e = a.copy()
    cv2.ellipse(e, (640, 400), (70, 14), 0, 0, 360, (210, 210, 220), -1, cv2.LINE_AA)
    e = cv2.GaussianBlur(e, (3, 3), 0)
    cv2.rectangle(e, (60, 60), (200, 170), (20, 20, 240), -1)                 # the tool also changed a corner
    e = np.clip(e.astype(int) + 5, 0, 255).astype(np.uint8)
    e = cv2.warpAffine(e, np.float32([[1, 0, 3], [0, 1, -2]]), (1280, 720), borderMode=cv2.BORDER_REPLICATE)
    cv2.imwrite("e.jpg", e)
    c, t = go("same", "a.png", "e.jpg", "--box", "520,340,240,120")
    say(c == 1 and "shifted by up to 3" in t and t.count("changed at") == 1, "a hidden second change and a shift are both found", t)
    c, t = go("fix", "mug", "v1", "e.jpg", "--for", "m3", "--box", "520,340,240,120")
    r = cv2.imread("frame-work/mug/versions/v4.png")
    m = np.ones(a.shape[:2], bool)
    m[340:460, 520:760] = False
    say(c == 0 and r is not None and (r[m] == a[m]).all() and "undone" in t, "the fix leaves every other pixel alone", t)
    say(r is not None and np.abs(r[400, 640].astype(int) - [210, 210, 220]).max() < 12 and np.abs(r[345:352, 530:750].astype(int) - a[345:352, 530:750]).mean() < 5, "the change is there, with no visible edge")
    say(go("fix", "mug", "v1", "a.png", "--for", "m3", "--box", "520,340,240,120")[0] == 1, "an edit that changed nothing is refused")
    say(go("fix", "mug", "v1", "e.jpg", "--for", "m3", "--box", "0,0,1280,700")[0] == 1, "a box over the whole picture isn't a fix")
    say(go("fix", "mug", "v1", "b.png", "--for", "m3", "--box", "520,340,240,120")[0] in (0, 1), "another picture doesn't crash it")
    e2 = a.copy()
    cv2.rectangle(e2, (420, 380), (900, 420), (230, 230, 230), -1)
    cv2.imwrite("e2.png", e2)
    say("cut off" in go("fix", "mug", "v1", "e2.png", "--for", "m3", "--box", "520,340,240,120")[1], "a change that runs past the box is noticed")
    # ---- stuck
    j = job.Job("mug").open()
    for k in list(j.versions("still")):
        if k not in ("v1", "v4"):
            j.state["rejected"].append(k)
    j.keep()
    answer({"v4": dict(poor, extra=[])})
    x = a.copy()
    for i in (1, 2):
        cv2.ellipse(x, (640, 400), (40 + 20 * i, 10 + 5 * i), 0, 0, 360, (255, 255 - 90 * i, 90 * i), -1)
        cv2.imwrite("f%d.png" % i, x)
        last = list(job.Job("mug").open().state["versions"])[-1] if i > 1 else "v4"
        go("fix", "mug", last, "f%d.png" % i, "--for", "m3", "--box", "520,340,240,120")
        new = list(job.Job("mug").open().state["versions"])[-1]
        if i == 1:
            whole, pics.LONGEST = pics.LONGEST, 640
            j = job.Job("mug").open()
            stage, looks = j.brief()
            t = j.brief_text(stage, looks)
            pics.LONGEST = whole
            say(looks[0]["boxes"] == ["260,170,120,60"] and "260,170,120,60" in t and "smaller copy, 640 by 360. The original is 1280 by 720" in t and new + "-view" in t, "a repair on a large picture is found in the copy, and the viewer is told it's smaller", t)
            say(list(j.open().state["versions"])[-1] == new and "-view" not in go("status", "--json")[1], "a copy isn't a version, and isn't listed")
        answer({new: dict(poor, extra=[])})
    j = job.Job("mug").open()
    say("Stop fixing it this way" in go("next", "mug")[1], "after two failed fixes it says to change the plan", go("next", "mug")[1])
    say("Closest: v1" in go("next", "mug")[1] or "Closest: v4" in go("next", "mug")[1], "a failed fix is never the one to build on", go("next", "mug")[1])
    say(answer({new: {k: (["yes", "fine"] if k != "extra" else []) for k in good}})[0] == 1, "the same note on every line is refused")
    wall = np.full((720, 1280, 3), (200, 215, 225), np.uint8)
    cv2.imwrite("wall.png", wall)
    dot = cv2.circle(wall.copy(), (640, 400), 30, (30, 30, 200), -1)
    pink = dot.copy()
    pink[322:478, 522:758] = np.clip(pink[322:478, 522:758].astype(int) + [6, -2, 4], 0, 255)
    cv2.imwrite("dot.png", dot), cv2.imwrite("pink.png", pink)
    say(not pics.put_back("wall.png", "dot.png", ["520,320,240,160"], "q.png")["notes"] and pics.put_back("wall.png", "pink.png", ["520,320,240,160"], "q.png")["notes"], "a faint patch on a plain wall is noticed, and a clean repair isn't blamed")
    job.Job("mug").open().reject("v4", "x")
    say(go("approve", "mug", "v4", "--words", "yes", "--even-so")[0] == 1, "a rejected version can't be approved")
    # ---- approve and finish
    answer({new: good})
    j = job.Job("mug").open()
    for t0 in j.state["versions"][new]["plain"]:
        print("      ", t0)
    say(go("approve", "mug", new, "--words", "I don't like it")[0] == 1, "a dislike isn't an approval")
    more = ["--even-so"] if j.missing(new) else []
    c, t = go("approve", "mug", new, "--words", "yes, that one", "--sha", "0" * 64, *more)
    say(c == 1 and "isn't the file the person saw" in t, "a yes to another file is refused", t)
    c, t = go("approve", "mug", new, "--words", "yes, that one", "--sha", json.load(open("frame-work/mug/state.json"))["versions"][new]["sha"].upper(), *more)
    say(c == 0 and "finish" in go("next", "mug")[1], "a real yes moves on", t)
    say(go("finish", "mug")[0] == 0 and "DONE" in go("next", "mug")[1], "the finished photo is saved")
    with open("frame-work/mug/versions/%s.png" % new, "ab") as f:
        f.write(b"x")
    say("DONE" not in go("next", "mug")[1], "a file changed after approval reopens it")

    # ---- clips
    bg = scene(5, 640, 360)

    def ball(i, n=48, at=None):
        f = bg.copy()
        cv2.circle(f, (int(320 + 90 * np.sin(2 * np.pi * i / n)) if at is None else at, 180), 30, (40, 40, 230), -1, cv2.LINE_AA)
        return f
    sway = [ball(i) for i in range(96)]
    film("sway.mp4", sway), cv2.imwrite("first.png", sway[0])
    c, t = go("clip", "sway.mp4", "--still", "first.png")
    say(c == 0, "a clean clip passes", t)
    bads = {"cut": ("jumps", sway[:40] + [255 - f for f in sway[40:]]), "flash": ("flickers", sway[:40] + [np.clip(sway[40].astype(int) + 60, 0, 255).astype(np.uint8)] + sway[41:]),
            "held": ("stands still", sway[:40] + [sway[40]] * 30), "frozen": ("nothing in it moves", [sway[0]] * 48),
            "pan": ("camera moves", [np.roll(f, i, 1)[:, 100:540] for i, f in enumerate(sway)])}
    for n, (word, seq) in bads.items():
        film(n + ".mp4", seq)
        c, t = go("clip", n + ".mp4")
        say(c == 1 and word in t, "found in a clip: " + word, t)
    say("isn't the approved still" in go("clip", "sway.mp4", "--still", "b.png")[1], "a clip that starts from another picture is found")
    real, clips.faces = clips.faces, lambda ps: None
    c, t = go("clip", "sway.mp4", "--still", "first.png")
    clips.faces = real
    say(c == 0 and "can't compare faces" in t, "a computer that can't compare faces says so, and doesn't blame the clip", t)
    green = [f.copy() for f in sway]
    for i in range(50, 60):
        green[i][(green[i][..., 2] > 200) & (green[i][..., 0] < 80)] = (40, 200, 40)
    film("green.mp4", green)
    c, t = go("clip", "green.mp4")
    say(c == 1 and "turned another colour" in t, "a thing that turns another colour is found", t)
    say(go("loop", "frozen.mp4", "z.gif", "--most", 2)[0] == 1, "a loop in which nothing moves isn't ok")
    # ---- loops
    c, t = go("loop", "sway.mp4", "o.gif", "--least", 1.5, "--most", 2.5)
    n = len(clips.frames("o.gif")) if os.path.exists("o.gif") else 0
    say(c == 0 and "cut from" in t and n > 10, "a natural loop is found", t)
    # A true loop whose still background slowly changes tone: the tone must not spoil the join, and the ball must keep moving
    tone = np.random.RandomState(4).randint(-4, 5, (12, 20)).astype(np.float32)
    tone = cv2.resize(tone, (sway[0].shape[1], sway[0].shape[0]), interpolation=cv2.INTER_NEAREST)[..., None]
    drift = [np.clip(f + tone * i / 47, 0, 255).astype(np.uint8) for i, f in enumerate(sway[:48])]
    plain = clips.loop_frames(drift, 24, 1.9, 2, "cut")[0]
    held, how = clips.loop_frames(drift, 24, 1.9, 2, "auto")
    tiny = lambda s: np.array([cv2.resize(x, (96, 54), interpolation=cv2.INTER_AREA).astype(np.float32) for x in s])
    say(clips.seam(tiny(plain)) > 1.8 and "held still" in how and clips.seam(tiny(held)) <= 1.8, "a faint change in the still parts can't spoil a loop", how)
    hit = [np.abs(h[..., 2].astype(int) - d[..., 2]).max() for h, d in zip(held[::6], drift[::6])]
    say(len(held) == len(drift) and max(hit) < 40, "holding the still parts leaves the moving thing alone", hit)
    j = object.__new__(job.Job)
    marks = []
    for change in ({}, {"width": 800, "seconds": 6}, {"must": ["two mugs"]}):
        j.ask = {"must": ["one mug"], "width": 640, "seconds": 3, **change}
        marks.append((j.mark(), j.mark(seen=True)))
    say(marks[0][0] != marks[1][0] and marks[0][1] == marks[1][1] != marks[2][1], "a new size needs a new yes but not a new viewing, and a new list needs both")
    film("grow.mp4", [cv2.circle(bg.copy(), (150 + 3 * i, 180), 30, (40, 40, 230), -1) for i in range(96)])
    say("blended" in go("loop", "grow.mp4", "g.mp4", "--most", 3)[1] and "backward" in go("loop", "grow.mp4", "h.gif", "--way", "bounce", "--most", 3)[1], "the other two ways work")
    go("loop", "sway.mp4", "tiny.gif", "--most", 2.5, "--mb", 0.35)
    say(not os.path.exists("tiny.gif") or os.path.getsize("tiny.gif") <= 350000, "a GIF never goes over its limit")
    say(go("loop", "sway.mp4", "none.gif", "--mb", 0.001)[0] == 1 and not os.path.exists("none.gif"), "an impossible limit is refused, with no file left")
    # ---- a GIF from start to finish
    go("new", "wave", "gif", "--words", "a red ball swaying, no text")
    p = "frame-work/wave/request.json"
    put(shape="16:9", use="a chat", style="flat drawing", must=["The ball is red", "There is one ball"], moves=["The ball sways left and right"], seconds=2)
    say("never is empty" in go("next", "wave")[1], "a 'no text' that was left off the list is noticed")
    put(assumed=["No text, so I left that off the list"])
    go("agree", "wave", "--words", "yes")
    open("frame-work/wave/prompt-still.txt", "w").write("One red ball floats in the middle of a colourful wall. There is one ball only, in a flat drawing style, in even light.")
    go("add", "wave", "first.png")
    json.dump({"v1": {"m1": y, "m2": ["yes", "one"], "extra": []}}, open("ans.json", "w"))
    go("judge", "wave", "ans.json")
    c, t = go("approve", "wave", "v1", "--words", "yes", "--even-so")
    say("prompt-move" in go("next", "wave")[1], "after the still, a GIF asks for the movement", t)
    open("frame-work/wave/prompt-move.txt", "w").write("The camera stays still. The red ball sways slowly to the left and right, and ends where it began.")
    say("as the first frame" in go("next", "wave")[1] and go("add", "wave", "a.png")[0] == 1, "it wants a clip that starts from the still")
    go("add", "wave", "sway.mp4")
    say("moments" in go("brief", "wave")[1] and os.path.exists("frame-work/wave/versions/v2-moments.png"), "a viewer gets the clip as moments in order")
    b = json.loads(go("brief", "wave", "--json")[1])["versions"][0]
    say(b["moments"] and b["view"].endswith("v2-moments.png") and b["file"].endswith("v2.mp4") and b["sha"] == json.load(open("frame-work/wave/state.json"))["versions"]["v2"]["sha"], "and a program gets the moments, with the clip's own sha", b)
    json.dump({"v2": {"m1": y, "m2": ["yes", "one"], "a1": y, "extra": []}}, open("ans.json", "w"))
    go("judge", "wave", "ans.json")
    row = lambda: {r["name"]: r for r in told("status", "--json")[1]["projects"]}["wave"]
    w, sway_sha = row(), hashlib.sha256(open("sway.mp4", "rb").read()).hexdigest()
    say(w["do"] == "choose" and w["finished"] is None and w["clip"] == "frame-work/wave/versions/v2.mp4" and w["clip_sha"] == sway_sha and w["picture"].endswith("v1.png"), "status names the clip that waits for the person, beside its still", w)
    c, w = told("finish", "wave", "--json")
    say(c == 1 and not w["ok"] and "isn't approved" in w["error"], "finishing too early is an error a program can read", w)
    c, t = go("approve", "wave", "v2", "--words", "yes please")
    real = clips.seam
    clips.seam = lambda seq: 3.0
    (c1, w), c2 = told("finish", "wave", "--json"), go("finish", "wave")[0]
    clips.seam = real
    say(c1 == 0 and w["ok"] and "a jump may show" in " ".join(w["warnings"]) and w["file"] == "frame-work/wave/result.gif" and w["sha"] == row()["finished"]["sha"], "a GIF that may jump is saved, and the warning is a field", w)
    say(c2 == 1, "without --json it still ends with code 1")
    path = os.environ["PATH"]
    os.environ["PATH"] = ""
    c1, w = told("finish", "wave", "--json")
    os.environ["PATH"] = path
    say(c1 == 1 and not w["ok"] and w["error"], "without ffmpeg a program still gets one object", w)
    c1, w = told("finish", "wave", "--json")
    say(c1 == 0 and w["warnings"] == [], "one that runs smoothly has no warning", w)
    say(c == 0 and go("finish", "wave")[0] == 0 and "DONE" in go("next", "wave")[1] and os.path.exists("frame-work/wave/result.gif"), "the GIF is finished", t)
    os.makedirs("frame-work/torn")
    open("frame-work/torn/state.json", "w").write("{")
    c, t = go("status", "--json")
    rows = {r["name"]: r for r in json.loads(t)["projects"]}
    say(c == 0 and rows["wave"]["type"] == "gif" and rows["wave"]["who"] == "done" and os.path.isfile(rows["wave"]["picture"]) and rows["wave"]["changed"].endswith("Z"), "status as JSON has a picture and the last change", t)
    w, hashed = rows["wave"], lambda f: hashlib.sha256(open(f, "rb").read()).hexdigest()
    say(w["finished"] == {"file": "frame-work/wave/result.gif", "sha": hashed("frame-work/wave/result.gif"), "current": True} and w["picture_sha"] == hashed(w["picture"]), "and names the finished file, with the sha of both", w)
    say(rows["mug"]["finished"] is None or rows["mug"]["finished"]["file"].startswith("frame-work/mug/"), "each project has its own finished file", rows["mug"])
    kept = open(w["picture"], "rb").read()
    open(w["picture"], "ab").write(b"x")
    w = {r["name"]: r for r in json.loads(go("status", "--json")[1])["projects"]}["wave"]
    say(w["picture_sha"] == hashlib.sha256(kept).hexdigest() != hashed(w["picture"]), "a picture swapped behind Frame's back doesn't match its sha", w)
    open(w["picture"], "wb").write(kept)
    say(rows["torn"]["who"] == "broken" and rows["torn"]["error"], "a broken request is an entry with an error", t)
    c, t = go("show", "wave", "--json")
    s = json.loads(t)
    v = s["versions"][0]
    say(c == 0 and s["list"][0]["id"] == "m1" and {x["sort"] for x in s["list"]} >= {"must", "moves"} and [x["state"] for x in s["stages"]] == ["approved", "approved"] and s["finished"]["current"], "show has the list, the stages and the finished file", t)
    say(v["unchanged"] and not v["waiting_for_viewer"] and v["answers"][0]["id"] and len(v["sha"]) == 64 and s["approvals"][0]["words"], "and each version with what the viewer saw", v)
    c, t = go("show", "nobody", "--json")
    say(c == 1 and "no project called nobody" in t, "a name that isn't there is an error")
    import shutil
    shutil.rmtree("frame-work/torn")
    go("reopen", "wave", "still", "--why", "another colour")
    say(row()["clip"] is None and row()["clip_sha"] is None, "a clip that is out isn't shown", row())
    say("v2" in job.Job("wave").open().state["rejected"], "a new still throws out the clips made from the old one")
    say("mug" in go("status")[1] and "wave" in go("status")[1], "status lists everything")
    os.chdir(HERE)
say(not subprocess.run(["grep", "-rliE", "mending|rohan|tavi|kabir|asha|train.seat|/Users/", HERE, "--include=*.md", "--include=*.json", "--include=*.swift", "--include=*.txt", "--include=frame", "--include=*.py", "--exclude=test_frame.py"], capture_output=True, text=True).stdout, "no story names or private paths are inside")
print("%d failed" % fails)
sys.exit(1 if fails else 0)
