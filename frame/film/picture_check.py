#!/usr/bin/env python3
"""Checks a finished picture against its plan, in numbers. Works for any story. Mac only for the people part.

  frame tool picture_check people IMAGE [--adult] [--like assets/char_X.png] [--scene SCENE.json]
  frame tool picture_check room   IMAGE (--room ROOM.json | --scene SCENE.json) [--out MARKED.png]
  frame tool picture_check hands  IMAGE [--expect left,right] [--sheet HANDS.png]
  frame tool picture_check writing IMAGE [--allow WORD ...]
  frame tool picture_check refs   SHEET.md [--attach A.png B.png ...]

people   --adult     at least 7 heads tall, no hand over 12.5% of height (one full figure in the picture)
         --like      same proportions as that character's approved sheet (one full standing figure in each picture)
         --scene     head sizes, places and number of people, against the staging plan
room     where every planned edge of the room landed, and the size of loose or held props. On a room not painted yet, also
         planned things that are covered up, and long lines on a wall, floor or ceiling that the plan doesn't have
hands    which are left and which right, from the viewer's left to right, and one enlarged picture of them all
writing  words that shouldn't be there, apart from the generator's own logo
refs     before sending: every picture is there, approved, unchanged since approval, a sane size, and named in the prompt

A MISS or an UNSURE exits 1. UNSURE means it couldn't measure, so look by eye.
It can't count fingers: tested 2026-12-25, two ways, and both missed most six-finger hands. Look at the --sheet picture.
It can't judge likeness: tested the same day, and it rated a father and son as the same person. Compare faces by eye.
It can't see what is attached on the generator's page, only the files on this computer.
"""
import argparse
import contextlib
import hashlib
import io
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
sys.path.insert(0, HERE)
import cv2
import numpy as np
import record
import stage

ADULT_HEADS, HAND_MAX = 7.0, 12.5       # the asset skill's limits for a whole figure
LIKE_HEAD, LIKE_HAND, LIKE_HIP = 0.08, 2.5, 4.0   # share, points, points (guesses, see test_picture.py)
SHOWS = 0.005                           # share of the picture a planned thing must cover before its absence counts
BESIDE = 0.2                            # share of the picture's width within which an invented line can explain a missing thing (guess)
PROP_OFF = 0.20                         # a cut-out can take in a little shadow, so allow more than for people (guess)
VOTES, AGREE = 10, 0.8                  # looks needed at a hand, and the share that must agree on its side
FOUND = 1 / 3                           # share of a thing's planned edges that must be found before it can pass; one edge alone may belong to its neighbour
REACH = 110                             # how far either side of a planned edge to look, in plate pixels
LONG, STEP, BIG = 0.3, 15, 200          # an invented line: share of the picture's height, change in lightness across it, and how many cm a
                                        # surface must span to count as a wall (set on three paintings, see test_picture.py)
SMALLEST, SHAPE = 1000, 0.01            # shortest long side of a reference, and how far its shape may differ from 16:9
misses = 0


def line(text, ok=None):
    """ok: True, False, None for information, or 'unsure'."""
    global misses
    ok = bool(ok) if isinstance(ok, np.bool_) else ok         # numpy's own False isn't False, and a MISS went uncounted
    misses += ok is False or ok == "unsure"
    print("%-7s %s" % ({None: "", True: "ok", False: "MISS", "unsure": "UNSURE"}[ok], text))


def picture(path):
    img = cv2.imread(path)
    if img is None:
        sys.exit("Can't read %s" % path)
    return img


# ---------------------------------------------------------------- people

def finder():
    """The Mac's own finder, built once and kept with the temporary files."""
    src = os.path.join(HERE, "mac_finder.swift")
    with open(src, "rb") as f:
        tag = hashlib.sha256(f.read()).hexdigest()[:12]
    exe = os.path.join(tempfile.gettempdir(), "mac_finder_" + tag)
    if not os.path.exists(exe):
        if not shutil.which("xcrun"):
            sys.exit("Can't build the finder: it needs a Mac with Apple's developer tools")
        part = "%s.%d" % (exe, os.getpid())
        r = subprocess.run(["xcrun", "swiftc", "-O", src, "-o", part], capture_output=True, text=True)
        if r.returncode:
            sys.exit("Can't build the finder:\n" + r.stderr[-600:])
        os.replace(part, exe)
    return exe


def look(what, path):
    with tempfile.TemporaryDirectory() as d:
        r = subprocess.run([finder(), what, path, d], capture_output=True, text=True)
        if r.returncode:
            sys.exit("The finder failed: " + r.stderr.strip()[-300:])
        got = json.loads(r.stdout)
        return got, [cv2.imread(m, 0) > 127 for m in got["masks"]]


def find_people(path):
    """Each person found: outline, crown, chin, joints and hand lengths, all in the picture's own pixels."""
    picture(path)
    got, masks = look("people", path)
    H, W = picture(path).shape[:2]

    def owner(pt):
        """The outline a point belongs to, or the nearest one within 15 px."""
        x, y = min(max(int(pt[0]), 0), W - 1), min(max(int(pt[1]), 0), H - 1)
        best = [(np.count_nonzero(p["mask"][max(0, y - 15):y + 16, max(0, x - 15):x + 16]), i) for i, p in enumerate(people)]
        n, i = max(best, default=(0, None))
        return people[i] if n else None
    people = []
    for m in masks:
        ys, xs = np.where(m)
        if len(ys) > 0.002 * m.size:
            people.append({"mask": m, "top": int(ys.min()), "foot": int(ys.max()), "x": (int(xs.min()), int(xs.max())), "hands": [],
                           "whole": ys.min() > 2 and ys.max() < H - 3 and xs.min() > 2 and xs.max() < W - 3})
    for f in got["faces"]:
        x, y, w, h = f["box"]
        p = owner((x + w / 2, y + h / 2))
        if p and "chin" in f:
            rows = np.where(p["mask"][:, max(0, int(x)):int(x + w)].any(1))[0]
            p.update(crown=int(rows.min()), chin=f["chin"][1], face=(x + w / 2, y + h / 2))
    for b in got["bodies"]:
        mid = b.get("neck_1_joint") or b.get("root")
        p = mid and owner(mid)
        if p:
            p["joints"] = b
    chain = ["VNHLKWRI", "VNHLKMMCP", "VNHLKMPIP", "VNHLKMDIP", "VNHLKMTIP"]
    for h in got["hands"]:
        if all(k in h for k in chain):
            p = owner(h["VNHLKMMCP"])
            if p:
                p["hands"].append(sum(math.dist(h[a], h[b]) for a, b in zip(chain, chain[1:])))
    return people


def proportions(path):
    """Heads tall, hand and hip height of the one full figure in a picture. Head includes hair."""
    people = [p for p in find_people(path) if p["whole"]]
    if len(people) != 1 or "chin" not in people[0]:
        return None
    p = people[0]
    tall, head = p["foot"] - p["crown"], p["chin"] - p["crown"]
    j = p.get("joints", {})
    eyes = [j[k][1] for k in ("left_eye_joint", "right_eye_joint") if k in j]
    hips = [j[k][1] for k in ("left_upLeg_joint", "right_upLeg_joint") if k in j]
    out = {"heads": tall / head, "hand": max(p["hands"]) / tall * 100 if p["hands"] else None,
           "hip": (p["foot"] - np.mean(hips)) / tall * 100 if hips else None}
    # Eyes sit halfway down a skull, which gives a second reading that tall hair can't spoil.
    out["skulls"] = max(out["heads"], tall / (2 * (p["chin"] - np.mean(eyes)))) if eyes else out["heads"]
    return out


def check_people(a):
    if not (a.adult or a.like or a.scene):
        sys.exit("Say what to check against: --adult, --like or --scene")
    if a.adult or a.like:
        got = proportions(a.image)
        if not got:
            line("needs exactly one person, fully in the picture, with the face showing", "unsure")
        else:
            line("%.1f heads tall with hair, %.1f without, hand %s, hips %s of height" % (
                got["heads"], got["skulls"], *("not found" if got[k] is None else "%.1f%%" % got[k] for k in ("hand", "hip"))))
        if got and a.adult:
            line("adult: %.1f heads tall, needs %g" % (got["skulls"], ADULT_HEADS), got["skulls"] >= ADULT_HEADS)
            line("adult: longest hand %s, limit %g%%" % ("not found" if got["hand"] is None else "%.1f%% of height" % got["hand"], HAND_MAX),
                 "unsure" if got["hand"] is None else got["hand"] <= HAND_MAX)
        if got and a.like:
            ref = proportions(a.like)
            if not ref:
                line("%s doesn't show one full figure with a face" % a.like, "unsure")
            else:
                off = ref["heads"] / got["heads"] - 1
                line("head is %+.0f%% in size for the body, against the approved sheet" % (off * 100), abs(off) <= LIKE_HEAD)
                for k, lim, name in (("hand", LIKE_HAND, "hand length"), ("hip", LIKE_HIP, "hip height")):
                    if got[k] is None or ref[k] is None:
                        line("%s: not found in both pictures" % name, "unsure")
                    else:
                        line("%s differs by %+.1f points of height" % (name, got[k] - ref[k]), abs(got[k] - ref[k]) <= lim)
    if a.scene:
        people_in_scene(a)


def people_in_scene(a):
    scene, room = stage.load_scene(a.scene)
    want, view = stage.sizes(scene, room), scene.get("view", "full")
    people, img = find_people(a.image), picture(a.image)
    k = room["size"][0] / img.shape[1]                          # picture pixels to plate pixels
    if abs(img.shape[1] / img.shape[0] - room["size"][0] / room["size"][1]) > SHAPE:
        return line("the picture is a different shape from the room's plate", False)
    planned = [p for p in scene.get("people", []) if p["name"] in want]
    if len(people) < len(planned):
        return line("%d people found, %d planned. People who touch can be read as one, so nobody was measured" % (len(people), len(planned)), "unsure")
    line("%d people found, %d planned" % (len(people), len(planned)), len(people) == len(planned))
    for q in people:
        q["mid"] = head_middle(q)
    left = list(people)
    for p in sorted(planned, key=lambda q: -want[q["name"]]["head.h"]):
        n, w = p["name"], want[p["name"]]
        scale = stage.project(room, [p["at"][0], 0, p["at"][1]], view)[2]
        q = min(left, key=lambda r: math.dist((r["mid"] * k, r["top"] * k), (w["middle.x"], w["crown.y"])))
        left = [r for r in left if r is not q]
        off = (q["mid"] * k - w["middle.x"]) / scale
        line("%s: head is %.0f cm %s of the plan" % (n, abs(off), "right" if off > 0 else "left"), abs(off) <= p["head"][0] * 0.75)
        if "chin" in q:
            r = (q["chin"] - q["crown"]) * k / w["head.h"]
            line("%s: head is %.2f times the planned height" % (n, r), abs(r - 1) <= stage.SIZE_OFF)
        else:
            line("%s: face not seen, so the head can't be measured. The plan makes it %.0f px wide, %.0f high in this picture" % (n, w["head.w"] / k, w["head.h"] / k), "unsure")


def head_middle(p):
    """Middle of the head in the outline, left to right. The face alone sits to one side when it's turned."""
    if "chin" in p:
        row, x = p["mask"][int((p["crown"] + p["chin"]) / 2)], int(p["face"][0])
    else:
        row = p["mask"][min(p["top"] + 40, p["mask"].shape[0] - 1)]
        x = int(np.mean(np.where(row)[0])) if row.any() else sum(p["x"]) // 2
    r = np.where(row)[0]
    runs = np.split(r, np.where(np.diff(r) > 1)[0] + 1) if len(r) else []
    mine = [q for q in runs if len(q) and q[0] - 5 <= x <= q[-1] + 5]
    return float(mine[0][0] + mine[0][-1]) / 2 if mine else float(x)


# ---------------------------------------------------------------- room

def box_edges(b):
    """The 12 edges of a box, named as you'd say them."""
    (x0, x1), (y0, y1), (z0, z1) = b["x"], b["y"], b["z"]
    side, level, deep = {x0: "left", x1: "right"}, {y0: "bottom", y1: "top"}, {z0: "back", z1: "front"}
    out = [("%s %s side" % (deep[z], side[x]), [x, y0, z], [x, y1, z]) for z in (z1, z0) for x in (x0, x1)]
    out += [("%s %s" % (deep[z], level[y]), [x0, y, z], [x1, y, z]) for z in (z1, z0) for y in (y1, y0)]
    return out + [("%s %s edge going back" % (side[x], level[y]), [x, y, z0], [x, y, z1]) for x in (x0, x1) for y in (y1, y0)]


def slopes(img, blur):
    g = cv2.GaussianBlur(cv2.cvtColor(img, cv2.COLOR_BGR2LAB).astype(np.float32), (0, 0), blur)
    return [(cv2.Sobel(g[..., c], cv2.CV_32F, 1, 0, ksize=3) / 8, cv2.Sobel(g[..., c], cv2.CV_32F, 0, 1, ksize=3) / 8) for c in range(3)]


def edge_shift(plan, got, p, q, away):
    """How far, in pixels along `away`, the painting's edge sits from the planned line p to q. None if it can't tell."""
    H, W = plan[0][0].shape
    n = max(2, int(math.dist(p, q) / 3))
    t = np.linspace(0.04, 0.96, n)[:, None]
    pts = np.float32(np.array(p) * (1 - t) + np.array(q) * t)
    pts = pts[(pts[:, 0] > 14) & (pts[:, 0] < W - 15) & (pts[:, 1] > 14) & (pts[:, 1] < H - 15)]
    if len(pts) < 10:
        return None

    def across(fields, at):
        x, y = np.float32(at[..., 0]), np.float32(at[..., 1])
        return sum(np.abs(cv2.remap(gx, x, y, cv2.INTER_LINEAR) * away[0] + cv2.remap(gy, x, y, cv2.INTER_LINEAR) * away[1]) for gx, gy in fields)
    shown = across(plan, pts[:, None])[:, 0] > 1.5                # only where the layout really shows this edge
    pts = pts[shown]
    if len(pts) < 12:
        return None
    offs = np.arange(-REACH, REACH + 1)
    at = pts[:, None] + offs[None, :, None] * np.float32(away)[None, None]
    inside = (at[..., 0] > 2) & (at[..., 0] < W - 3) & (at[..., 1] > 2) & (at[..., 1] < H - 3)
    seen = inside.mean(0) > 0.6

    def lines_beside(fields):
        v, up = np.where(inside, across(fields, at), np.nan), np.zeros(len(offs))
        up[seen] = np.nanmedian(v[:, seen], axis=0)               # a real edge is there along most of the line
        return up, [i for i in range(1, len(offs) - 1) if up[i] >= up[i - 1] and up[i] > up[i + 1]]
    line_up, peaks = lines_beside(got)
    planned, own = lines_beside(plan)
    taken = [i for i in own if planned[i] > 1.5 and abs(offs[i]) > 8]          # other edges of the plan, running beside this one
    peaks = [i for i in peaks if not any(abs(i - j) <= 4 for j in taken)]
    top = max((line_up[i] for i in peaks), default=0)
    if top < 0.8 or top < 3 * np.median(line_up):
        return None
    good = [i for i in peaks if line_up[i] >= 0.5 * top]
    return int(offs[min(good, key=lambda i: abs(offs[i]))])


def check_room(a):
    if bool(a.room) == bool(a.scene):
        sys.exit("Give --room or --scene, one of them")
    scene = None
    if a.scene:
        scene, room = stage.load_scene(a.scene)
    else:
        room = stage.load_room(a.room)
        faults = stage.room_faults(room)
        if faults:
            sys.exit("Stopped: the room file has mistakes.\n" + "\n".join("  - " + f for f in faults))
    W, H = room["size"]
    img = picture(a.image)
    if abs(img.shape[1] / img.shape[0] - W / H) > SHAPE:
        return line("the picture is %dx%d, a different shape from the room's plate" % (img.shape[1], img.shape[0]), False)
    img = cv2.resize(img, (W, H), interpolation=cv2.INTER_AREA if img.shape[1] > W else cv2.INTER_CUBIC)
    plate = os.path.join(ROOT, room["plate"])
    with tempfile.TemporaryDirectory() as d:
        grey = os.path.join(d, "grey.png")
        stage.blockout(room, grey)
        planned = os.path.exists(plate) and picture(plate).shape == picture(grey).shape and np.array_equal(picture(plate), picture(grey))
        if planned:
            against_layout(room, picture(grey), img, a.out, scene)
        else:
            against_plate(scene, room, img, a, d)


def is_wall(b):
    """A wall, floor or ceiling: wide in two directions."""
    return sum(b[k][1] - b[k][0] >= BIG for k in "xyz") >= 2


def long_lines(img, fields):
    """Straight painted lines, strongest first. A line counts if its edge shows along most of its length, as in edge_shift."""
    H, W = img.shape[:2]
    small = cv2.resize(cv2.GaussianBlur(cv2.cvtColor(img, cv2.COLOR_BGR2LAB), (0, 0), 5), None, fx=0.5, fy=0.5, interpolation=cv2.INTER_AREA)
    marks = np.zeros(small.shape[:2], np.uint8)
    for c in range(3):
        marks |= cv2.Canny(small[..., c], 8, 20)
    found = cv2.HoughLinesP(marks, 1, math.pi / 360, 50, minLineLength=LONG * H * 0.35, maxLineGap=20)
    at = lambda f, pts: cv2.remap(f, np.float32(pts[..., 0]), np.float32(pts[..., 1]), cv2.INTER_LINEAR)
    offs, best = np.arange(-40, 41), []
    for t in [] if found is None else found.reshape(-1, 4) * 2.0:
        d = (t[2:] - t[:2]) / math.dist(t[:2], t[2:])
        away, mid = np.array([-d[1], d[0]]), (t[:2] + t[2:]) / 2
        run = np.arange(-math.hypot(W, H), math.hypot(W, H), 4.0)          # carry it on both ways, to find where it really ends
        pts = mid + run[:, None] * d
        ok = (pts[:, 0] > 3) & (pts[:, 0] < W - 4) & (pts[:, 1] > 3) & (pts[:, 1] < H - 4)
        run, pts = run[ok], pts[ok]
        if len(run) < 20:
            continue
        near = pts[:, None] + offs[None, :, None] * away
        v = sum(np.abs(at(gx, near) * away[0] + at(gy, near) * away[1]) for gx, gy in fields)
        on, off = v[:, 36:45].max(1), np.median(v, 1)
        shows = np.convolve(np.pad((on > np.maximum(0.8, 2 * off)).astype(float), 7, "edge"), np.ones(15) / 15, "valid") > 0.55
        i = j = int(np.argmin(np.abs(run)))
        while i > 0 and shows[i - 1]:
            i -= 1
        while j < len(run) - 1 and shows[j + 1]:
            j += 1
        if run[j] - run[i] >= LONG * H and np.median(v[i:j + 1], 0)[36:45].max() > 3 * np.median(v[i:j + 1]):
            best.append((float(np.median(on[i:j + 1]) * (run[j] - run[i])), pts[i], pts[j]))
    return [(p, q) for _, p, q in sorted(best, key=lambda t: -t[0])]


def not_planned(room, plan, img, what, people):
    """Long lines on a wall, floor or ceiling where the plan has one plain surface and no edge anywhere near."""
    H, W = what.shape
    lab = cv2.GaussianBlur(cv2.cvtColor(img, cv2.COLOR_BGR2LAB).astype(np.float32), (0, 0), 4)[..., 0]
    names = list(room["fixed"])
    wall = np.isin(what, [i for i, n in enumerate(names) if is_wall(room["fixed"][n])])
    at = lambda f, pts: cv2.remap(f, np.float32(pts[..., 0]), np.float32(pts[..., 1]), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
    out = []
    for p, q in long_lines(img, slopes(img, 3)):
        n = math.dist(p, q)
        if n < LONG * H:
            continue
        d = (q - p) / n
        away, pts = np.array([-d[1], d[0]]), p + np.linspace(0.03, 0.97, 60)[:, None] * (q - p)
        if at(wall.astype(np.float32), pts).mean() < 0.6 or (people is not None and at(people.astype(np.float32), pts).mean() > 0.3):
            continue
        near = pts[:, None] + np.arange(-REACH, REACH + 1, 2)[None, :, None] * away
        across = sum(np.abs(at(gx, near) * away[0] + at(gy, near) * away[1]) for gx, gy in plan)
        along = sum(np.abs(at(gx, near) * d[0] + at(gy, near) * d[1]) for gx, gy in plan)
        if ((across > 1.5) & (along < 0.2 * across)).any(1).mean() >= 0.5:      # the plan has an edge that runs beside it
            continue
        sides = [np.median([at(lab, pts + away * s * o) for o in range(18, 80, 6)], 0) for s in (1, -1)]
        if abs(np.median(sides[0] - sides[1])) >= STEP:
            if any(max(abs(away @ (p - o[0])), abs(away @ (q - o[0]))) < 50 and max(p @ d, q @ d) > min(o[0] @ d, o[1] @ d) and min(p @ d, q @ d) < max(o[0] @ d, o[1] @ d) for o in out):
                continue                                                         # the other edge of one already found
            i = np.bincount(what[np.clip(pts[:, 1].astype(int), 0, H - 1), np.clip(pts[:, 0].astype(int), 0, W - 1)] + 1).argmax() - 1
            out.append((p, q, names[i] if i >= 0 else "background"))
    return out


def against_layout(room, grey, img, out, scene=None):
    """The room isn't painted yet, so check every edge of the grey layout, then say sizes in cm."""
    what = stage.seen_by(room)[0]
    view = (scene or {}).get("view", "full")
    if room["views"][view] != [0, 0, room["size"][0], room["size"][1]]:
        sys.exit("Stopped: this checks the whole plate, and the scene uses the view '%s'" % view)
    people = None
    if scene and scene.get("people"):
        with tempfile.TemporaryDirectory() as d:
            cv2.imwrite(os.path.join(d, "i.png"), img)
            masks = look("people", os.path.join(d, "i.png"))[1]
        people = cv2.dilate(np.any(masks, 0).astype(np.uint8), np.ones((25, 25))) > 0 if masks else None
    extra = not_planned(room, slopes(grey, 1.5), img, what, people)
    shows = {n: ((what == i) & (True if people is None else ~people)).mean() for i, n in enumerate(room["fixed"])}
    plan, got, cam, marks = slopes(grey, 1.5), slopes(img, 2.0), room["camera"], img.copy()
    found, way, hoped = {}, {}, {}
    for name, b in room["fixed"].items():
        if is_wall(b):                                           # a whole wall has no edges in view
            continue
        for edge, p, q in box_edges(b):
            if max(p[2], q[2]) >= cam["z"] - 1:
                continue
            P, Q = (np.array(stage.project(room, v)[:2]) for v in (p, q))
            run = Q - P
            if np.hypot(*run) < 30:
                continue
            away = np.array([-run[1], run[0]]) / np.hypot(*run)
            away = away * (1 if (away[0] if abs(away[0]) > abs(away[1]) else away[1]) > 0 else -1)      # right, or down
            own = edge_shift(plan, plan, P, Q, away)
            if abs(own or 0) > 4:                                 # the layout itself has a clearer line close by
                continue
            hoped[name] = hoped.get(name, 0) + (own is not None)
            s = edge_shift(plan, got, P, Q, away)
            if s is None:
                continue
            found[(name, edge)] = s
            way[(name, edge)] = ("left", "right") if abs(away[0]) > abs(away[1]) else ("up", "down")
            tone = (0, 200, 0) if abs(s) <= stage.ROOM_PX else (0, 0, 255)
            for v, c, th in ((0, (0, 255, 255), 1), (s, tone, 3)):
                cv2.line(marks, tuple(int(i) for i in P + away * v), tuple(int(i) for i in Q + away * v), c, th, cv2.LINE_AA)
    if len(found) < 4:
        line("only %d planned edges could be found in the picture" % len(found), "unsure")
    for name in room["fixed"]:
        mine = {e: s for (n, e), s in found.items() if n == name}
        if not mine:
            if shows[name] > SHOWS and not is_wall(room["fixed"][name]):
                xs = np.where((what == list(room["fixed"]).index(name)).any(0))[0]
                beside = any(max(p[0], q[0]) > xs[0] - BESIDE * img.shape[1] and min(p[0], q[0]) < xs[-1] + BESIDE * img.shape[1] for p, q, _ in extra)
                line("%s: should fill %.1f%% of the picture, but none of its edges could be found%s" % (name, shows[name] * 100, ", and something the plan doesn't have is painted beside it" if beside else ""), False if beside else "unsure")
            continue
        off = {e: s for e, s in mine.items() if abs(s) > stage.ROOM_PX}
        b, text, lost = room["fixed"][name], [], False
        k = cam["f"] / max(1, cam["z"] - b["z"][1])
        for lo, hi, axis, word in (("front left side", "front right side", "x", "wide"), ("front top", "front bottom", "y", "high")):
            real = b[axis][1] - b[axis][0]
            if lo in mine and hi in mine and real >= 5:                         # a thinner thing can't be measured from a painting
                # lines are looked for REACH px either side, so a thing smaller than that can be given its neighbour's, or its own pattern's
                if real * k < REACH or max(abs(mine[lo]), abs(mine[hi])) > real * k / 2:
                    lost = True
                    continue
                text.append("%.0f cm %s, plan %.0f" % (real + (mine[hi] - mine[lo]) / k, word, real))
        if lost:                                                 # one way in doubt puts the whole thing in doubt, so the other size goes too
            text = ["can't tell its size, because it's small or far off, and the lines may belong to something else. Look by eye"]
        if off:
            text.append("off: " + ", ".join("%s %d px %s" % (e, abs(s), way[(name, e)][s > 0]) for e, s in off.items()))
        if not off and hoped[name] < 2:
            line("%s: too little of it is in view to check" % name)
            continue
        few = not off and (len(mine) < 2 or len(mine) < FOUND * hoped[name])
        if few:
            text.append("only %d of its %d edges could be found, so it may not be there" % (len(mine), hoped[name]))
        line("%s: %d of %d edges in place%s" % (name, len(mine) - len(off), len(mine), "; " + "; ".join(text) if text else ""), "unsure" if few else not off)
    for p, q, on in extra:
        (x0, y0), (x1, y1) = sorted((p, q), key=lambda t: t[1])
        line("not in the plan: a long line on the %s, from %d,%d to %d,%d. Is it a wall, corner or object that shouldn't be there?" % (on, x0, y0, x1, y1), "unsure")
        cv2.line(marks, (int(x0), int(y0)), (int(x1), int(y1)), (255, 0, 255), 6, cv2.LINE_AA)
    if not extra and len(found) >= 4:
        line("no long line the plan doesn't have", True)
    if out:
        cv2.imwrite(out, marks)
        line("yellow is the plan, green or red is the painting, pink isn't in the plan: %s" % out)


def against_plate(scene, room, img, a, d):
    """The room is already painted: did it move, and are the loose props the planned size?"""
    scene = scene or {"room": "", "people": [], "props": []}
    small, out = os.path.join(d, "img.png"), a.out or os.path.join(d, "out.png")
    cv2.imwrite(small, img)
    with contextlib.redirect_stdout(io.StringIO()) as said:
        moved = stage.compare(scene, room, small, out)
    for t in said.getvalue().strip().split("\n"):
        t = t.strip()
        last = "parts of the room" in t
        line(t.split(" Yellow is")[0] if last else t, (not moved) if last else None)
    if not scene.get("props"):
        return
    want, (H, W) = stage.sizes(scene, room), img.shape[:2]
    masks = look("people", small)[1]
    people = np.any(masks, 0) if masks else None
    for p in scene["props"]:
        w = want[p["name"]]
        if w["top.y"] > H - 10 or not 0 < w["middle.x"] < W:
            continue
        wide = prop_width(img, w, d, people)
        if wide is None:
            line("%s: can't be told apart from what's round it. Box it and use: frame tool stage measure" % p["name"], "unsure")
        else:
            r = wide / w["w"]
            line("%s: about %.2f times the planned width, without handle or spout (%d px, plan %.0f)" % (p["name"], r, wide, w["w"]), abs(r - 1) <= PROP_OFF)


def prop_width(img, w, d, people=None):
    """Width of the body of one planned prop, without handle, spout or poured tea. None unless two looks agree.

    People are cut away first, so a thing in someone's hand can still be measured."""
    H, W = img.shape[:2]
    cx, cy, found = w["middle.x"], w["top.y"] + w["h"] / 2, []
    size = max(9, int(0.35 * min(w["w"], w["h"]))) | 1            # anything thinner than this is a handle, spout or stream
    round_ = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (size, size))
    for i, wider in enumerate((1.3, 1.6, 2.0, 2.4)):
        r = wider * max(w["w"], w["h"])
        x0, y0, x1, y1 = int(max(0, cx - r)), int(max(0, cy - r)), int(min(W, cx + r)), int(min(H, cy + r))
        k = 768 / (x1 - x0)
        crop = os.path.join(d, "crop%d.png" % i)
        cv2.imwrite(crop, cv2.resize(img[y0:y1, x0:x1], None, fx=k, fy=k, interpolation=cv2.INTER_CUBIC))
        masks = look("object", crop)[1]
        if not masks:
            continue
        m = cv2.resize(np.any(masks, 0).astype(np.uint8), (x1 - x0, y1 - y0))
        if people is not None:
            m[cv2.dilate(people[y0:y1, x0:x1].astype(np.uint8), np.ones((5, 5))) > 0] = 0
        n, _, st, mid = cv2.connectedComponentsWithStats(cv2.morphologyEx(cv2.copyMakeBorder(m, 1, 1, 1, 1, cv2.BORDER_CONSTANT), cv2.MORPH_OPEN, round_))
        for j in range(1, n):
            x, y, bw, bh, area = st[j]
            near = math.dist((mid[j][0] + x0, mid[j][1] + y0), (cx, cy)) < 0.75 * max(w["w"], w["h"])
            inside = x > 3 and y > 3 and x + bw < m.shape[1] - 2 and y + bh < m.shape[0] - 2
            if near and inside and 0.4 * w["w"] < bw < 2.5 * w["w"] and 0.4 * w["h"] < bh < 2.5 * w["h"]:
                found.append(int(bw))
    found.sort()
    pairs = [(a + b) / 2 for a, b in zip(found, found[1:]) if b <= 1.08 * a]
    return pairs[0] if pairs and found[-1] <= 1.25 * found[0] else None


# ---------------------------------------------------------------- hands and writing

def find_hands(path):
    """Every hand, with its side put to a vote over 20 turned, shrunk and mirrored copies. One look can be wrong."""
    img = picture(path)

    def ask(files):
        r = subprocess.run([finder(), "hands"] + files, capture_output=True, text=True)
        if r.returncode:
            sys.exit("The finder failed: " + r.stderr.strip()[-300:])
        return [json.loads(t) for t in r.stdout.splitlines()]
    out = []
    with tempfile.TemporaryDirectory() as d:
        for n, h in enumerate(ask([path])[0]):
            P = np.array(list(h["pts"].values()))
            c, r = (P.min(0) + P.max(0)) / 2, max(np.ptp(P, axis=0).max() * 0.85, 40)
            k = 420 / (2 * r)
            near = cv2.warpAffine(img, np.float32([[k, 0, (r - c[0]) * k], [0, k, (r - c[1]) * k]]), (420, 420), flags=cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)
            jobs = []
            for turn in (-30, -15, 0, 15, 30):
                for small in (0.75, 1.0):
                    v = cv2.warpAffine(near, cv2.getRotationMatrix2D((210, 210), turn, small), (420, 420), borderMode=cv2.BORDER_REPLICATE)
                    for mirror in (False, True):
                        f = os.path.join(d, "%d_%d.png" % (n, len(jobs)))
                        cv2.imwrite(f, v[:, ::-1] if mirror else v)
                        jobs.append((f, mirror))
            votes = {"left": 0, "right": 0}
            for (_, mirror), got in zip(jobs, ask([f for f, _ in jobs])):
                mid = [(math.dist(np.mean(list(g["pts"].values()), axis=0), (210, 210)), g["side"]) for g in got]
                far, side = min(mid, default=(999, "?"))
                if far < 90 and side in votes:
                    votes[side if not mirror else {"left": "right", "right": "left"}[side]] += 1
            total, side = sum(votes.values()), max(votes, key=votes.get)
            sure = total >= VOTES and votes[side] >= AGREE * total
            out.append({"side": side if sure else None, "votes": votes, "at": c, "r": r})
    return sorted(out, key=lambda h: h["at"][0])


def check_hands(a):
    hands, img = find_hands(a.image), picture(a.image)
    want = a.expect.split(",") if a.expect else []
    if any(w not in ("left", "right", "any") for w in want):
        sys.exit("--expect takes left, right or any for each hand, from the viewer's left, with commas")
    if want:
        line("%d hands found, %d expected" % (len(hands), len(want)), True if len(hands) == len(want) else "unsure")
    elif not hands:
        line("no hands found. It misses many drawn ones, so look yourself, or say what you expect with --expect", "unsure")
    for i, h in enumerate(hands):
        v = "%d of %d looks say %s" % (max(h["votes"].values()), sum(h["votes"].values()), max(h["votes"], key=h["votes"].get))
        w = want[i] if len(want) == len(hands) else None
        text = "hand %d, at x %d y %d: %s" % (i + 1, *h["at"], "a %s hand (%s)" % (h["side"], v) if h["side"] else "can't tell left from right (%s)" % v)
        line(text + (", expected %s" % w if w and w != "any" else ""), None if w in (None, "any") else "unsure" if h["side"] is None else h["side"] == w)
    if hands and a.sheet:
        tiles = []
        for i, h in enumerate(hands):
            k = 600 / (2 * h["r"])
            t = cv2.warpAffine(img, np.float32([[k, 0, (h["r"] - h["at"][0]) * k], [0, k, (h["r"] - h["at"][1]) * k]]), (600, 600), flags=cv2.INTER_CUBIC)
            for c, th in (((0, 0, 0), 5), ((255, 255, 255), 2)):
                cv2.putText(t, "hand %d" % (i + 1), (10, 32), 0, 1, c, th, cv2.LINE_AA)
            tiles.append(t)
        cv2.imwrite(a.sheet, np.hstack(tiles))
    line("fingers aren't counted: look at %s" % (a.sheet if hands and a.sheet else "each hand, or make one picture of them with --sheet"))


def check_writing(a):
    r = subprocess.run([finder(), "writing", a.image], capture_output=True, text=True)
    if r.returncode:
        sys.exit("Can't read %s" % a.image)
    seen = []
    for t in json.loads(r.stdout):
        logo = t["at"][0] > 0.8 and t["at"][1] > 0.9               # Grok stamps its own name there
        if t["sure"] >= 0.9 and not logo and len(re.findall(r"\w", t["text"])) > 1 and t["text"].lower() not in [w.lower() for w in a.allow]:
            seen.append('"%s"' % t["text"])
    line("writing in the picture: " + ", ".join(seen) if seen else "no stray writing it can read", not seen)


# ---------------------------------------------------------------- references

def check_refs(a):
    try:
        with open(a.sheet) as f:
            sheet = f.read()
    except OSError as e:
        sys.exit("Can't read the sheet: %s" % e)
    head = sheet.split("\n## ")[0]
    frames, makes = (re.findall(r"^%s: *(\S.*?) *$" % k, head, re.M) for k in ("Frame", "Makes"))
    files = a.attach if a.attach else [f for f in frames if f not in makes]
    files = [os.path.relpath(os.path.join(ROOT, f), ROOT) if not os.path.isabs(f) else os.path.relpath(f, ROOT) for f in files]
    if not a.attach:
        line("checking the sheet's own Frame list. Before a send, give the exact pictures in order with --attach")
    if not files:
        line("no pictures to attach")
    seen = {}
    for i, f in enumerate(files, 1):
        full, bad, note = os.path.join(ROOT, f), [], []
        if f not in frames:
            bad.append("the sheet doesn't list it as a Frame, so it wasn't reviewed")
        if not os.path.isfile(full):
            line("Image %d, %s: isn't there" % (i, f), False)
            continue
        with open(full, "rb") as h:
            tag = hashlib.sha256(h.read()).hexdigest()
        if tag in seen:
            bad.append("the same picture as Image %d" % seen[tag])
        seen.setdefault(tag, i)
        if f.lower().endswith((".mp4", ".mov")):
            note.append("a clip, use: frame tool clip_check")
        else:
            img = cv2.imread(full)
            if img is None:
                line("Image %d, %s: can't be opened as a picture" % (i, f), False)
                continue
            h, w = img.shape[:2]
            note.append("%dx%d" % (w, h))
            if max(w, h) < SMALLEST:
                bad.append("too small, under %d px" % SMALLEST)
            bad += stale_layout(full, img)
        top = f.split(os.sep)[0]
        if f.startswith("assets" + os.sep):
            state = record.state(ROOT, f)
            if state != "approved":
                bad.append({"changed": "changed since the person approved it", "rejected": "the person rejected it"}.get(state, "nobody has approved it"))
        elif top not in ("previz",):
            bad.append("neither an approved picture nor a layout")
        line("Image %d, %s: %s" % (i, f, "; ".join(bad or note)), not bad)
    m = re.search(r"^## Prompt[^\n]*\n(.*?)(?=^## |\Z)", sheet, re.M | re.S)
    if not m:
        return line("the sheet has no prompt")
    named = {int(n) for n in re.findall(r"\bImage (\d+)\b", m.group(1))}
    extra, unused = sorted(named - set(range(1, len(files) + 1))), sorted(set(range(1, len(files) + 1)) - named)
    if extra:
        line("the prompt names Image %s, but only %d will be attached" % (", ".join(map(str, extra)), len(files)), False)
    if unused:
        line("the prompt never says what Image %s is for" % ", ".join(map(str, unused)), False)
    if not extra and not unused:
        line("the prompt names every picture, and no others", True)


def stale_layout(full, img):
    """A layout must still be what its room or scene file draws today."""
    if os.path.dirname(os.path.relpath(full, ROOT)) != os.path.join("previz", "layouts"):
        return []
    base = os.path.splitext(os.path.basename(full))[0]
    scene, room = os.path.join(ROOT, "previz", "scenes", base + ".json"), os.path.join(ROOT, "previz", "rooms", re.sub(r"_blockout$", "", base) + ".json")
    with tempfile.TemporaryDirectory() as d:
        out = os.path.join(d, "x.png")
        if os.path.exists(scene):
            s, r = stage.load_scene(scene)
            for plain in (False, True):
                stage.draw(s, r, out, plain)
                if np.array_equal(cv2.imread(out), img):
                    return []
        elif os.path.exists(room):
            stage.blockout(stage.load_room(room), out)
            if np.array_equal(cv2.imread(out), img):
                return []
        else:
            return ["no scene or room file draws this layout"]
    return ["out of date: its plan has changed since it was drawn"]


def main(argv=None):
    global misses
    misses = 0
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="what", required=True)
    q = sub.add_parser("people")
    q.add_argument("image")
    q.add_argument("--adult", action="store_true")
    q.add_argument("--like")
    q.add_argument("--scene")
    q = sub.add_parser("room")
    q.add_argument("image")
    q.add_argument("--room")
    q.add_argument("--scene")
    q.add_argument("--out")
    q = sub.add_parser("hands")
    q.add_argument("image")
    q.add_argument("--expect")
    q.add_argument("--sheet")
    q = sub.add_parser("writing")
    q.add_argument("image")
    q.add_argument("--allow", nargs="+", default=[])
    q = sub.add_parser("refs")
    q.add_argument("sheet")
    q.add_argument("--attach", nargs="+")
    a = p.parse_args(argv)
    {"people": check_people, "room": check_room, "refs": check_refs, "hands": check_hands, "writing": check_writing}[a.what](a)
    return misses


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
