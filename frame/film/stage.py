#!/usr/bin/env python3
"""Staging math for any story. Works out what a real room allows and what the camera sees.

  frame tool stage room  previz/rooms/ROOM.json                 does the 3D room match its painted plate?
  frame tool stage blockout previz/rooms/ROOM.json OUT.png     grey boxes for a room that isn't painted yet
  frame tool stage place previz/places/PLACE.json [OUT.png]     what every camera view of one place shows, side by side
  frame tool stage solve previz/rooms/ROOM.json                 work out the camera from the landmarks
  frame tool stage check previz/scenes/SCENE.json               can this staging happen, and does it show?
  frame tool stage sizes previz/scenes/SCENE.json               pixel sizes to expect in the picture
  frame tool stage measure previz/scenes/SCENE.json IMAGE cup.w=105   compare a drawn size with the room
  frame tool stage draw  previz/scenes/SCENE.json OUT.png [--plain]   grey figures in the room
  frame tool stage compare previz/scenes/SCENE.json IMAGE OUT.png     did the room move? plan outlined on the result

It can't tell whether the numbers in a scene are honest, and a pass isn't a reality-sheet verdict.
The blind review and the user still decide. Limits marked "guess" haven't been tested.
"""
import json
import math
import os
import sys

ROOT = os.environ.get("FRAME_PROJECT") or os.getcwd()      # the person's project. Frame's own files sit beside this one
ARM = 0.41        # shoulder to palm as a share of height; the 12A sheet used 45 of 110 and 70 of 175
SHOULDER = 0.82   # shoulder height as a share of height
UPPER, FORE = 0.175, 0.215   # shoulder to elbow, and elbow to mid-hand, as shares of height
BONE_OFF = 0.12   # how far a given elbow may miss those lengths (guess)
SIT, SIT_SHOULDER = 0.52, 0.34   # crown and shoulder above the seat, as shares of standing height
TOUCH = 3         # cm that counts as touching
ROOM_PX = 12      # how far a landmark may miss, in plate pixels
SIZE_OFF = 0.12   # drawn size may differ from the room by this share (guess)
CANON_OFF = 0.05
SAME_ROOM = 0.35  # share of the picture that must still line up with the plate (guess, see test_stage.py)
PUSH_MAX = 2.0    # enlargement of the plate before the generator has to invent detail (guess: 3.6x and 5x both failed)


def load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (OSError, ValueError) as e:
        sys.exit("Stopped: can't read %s (%s)" % (path, e))


def load_scene(path):
    """A scene and its room. A misspelt word must stop here, or the check it switches off would pass in silence."""
    s = load(path)
    faults = scene_faults(s)
    if not faults:
        room = load_room(os.path.join(ROOT, "previz", "rooms", s["room"] + ".json"))
        faults = room_faults(room)
        if not faults and s.get("view", "full") not in room["views"]:
            faults = ["the room has no view called '%s'" % s["view"]]
    if faults:
        sys.exit("Stopped: the file has mistakes, so nothing was checked.\n" + "\n".join("  - " + f for f in faults))
    return s, room


def turned(b, turn, origin):
    """One of the place's boxes as a view sees it. The camera always looks along -z; `turn` is which way that is in the place:
    0 at the wall the place is drawn from, 90 towards the place's +x, 180 back from it, 270 towards its -x."""
    (x0, x1), (z0, z1), (ox, oz) = b["x"], b["z"], origin
    x, z = {0: ([x0 - ox, x1 - ox], [z0 - oz, z1 - oz]), 90: ([z0 - oz, z1 - oz], [ox - x1, ox - x0]),
            180: ([ox - x1, ox - x0], [oz - z1, oz - z0]), 270: ([oz - z1, oz - z0], [x0 - ox, x1 - ox])}[turn]
    return dict(b, x=x, z=z)


def known_sizes():
    """The story's real sizes, if the project has written them down."""
    path = os.path.join(ROOT, "previz", "canon.json")
    return load(path) if os.path.isfile(path) else {}


def load_room(path):
    """A room file is one camera view. Its fixed things come from its place, so two views can't disagree about them."""
    r, name = load(path), os.path.splitext(os.path.basename(path))[0]
    if "same_as" in r:
        base = load(os.path.join(ROOT, "previz", "rooms", r["same_as"] + ".json"))
        if "same_as" in base or set(r) & {"fixed", "camera", "views", "landmarks", "place"}:
            sys.exit("Stopped: %s is the same as %s, so it can only change the plate, the shades and the note" % (name, r["same_as"]))
        r = dict(base, **{k: v for k, v in r.items() if k != "same_as"})
    places = os.path.join(ROOT, "previz", "places")
    if "place" not in r:
        own = [p[:-5] for p in (os.listdir(places) if os.path.isdir(places) else []) if p.endswith(".json") and name.startswith(p[:-5])]
        if own:
            sys.exit("Stopped: %s has its own list of fixed things, but there is one plan for that place. Use \"place\": \"%s\"" % (name, max(own, key=len)))
        return r
    if "fixed" in r:
        sys.exit("Stopped: %s lists fixed things of its own. They belong in previz/places/%s.json, where every view gets them" % (name, r["place"]))
    if r.get("turn", 0) not in (0, 90, 180, 270) or not nums(2)(r.get("origin", [0, 0])):
        sys.exit("Stopped: %s needs a turn of 0, 90, 180 or 270, and an origin of [x, z]" % name)
    fixed, shades = load(os.path.join(places, r["place"] + ".json"))["fixed"], r.get("shades", {})
    if set(shades) - set(fixed):
        sys.exit("Stopped: %s shades things the place doesn't have: %s" % (name, ", ".join(sorted(set(shades) - set(fixed)))))
    r["fixed"] = {n: turned(dict(b, **({"shade": shades[n]} if n in shades else {})), r.get("turn", 0), r.get("origin", [0, 0])) for n, b in fixed.items()}
    return r


def num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)


def size(v):
    return num(v) and v > 0


def nums(n):
    return lambda v: isinstance(v, list) and len(v) == n and all(num(x) for x in v)


def word(v):
    return isinstance(v, str) and bool(v.strip())


def each(kind):
    return lambda v: isinstance(v, list) and all(isinstance(x, dict) for x in v)


SEEN = ("face", "three-quarter", "profile", "lost profile", "back")
# name: (test, required)
SCENE = {"room": (word, True), "view": (word, False), "sheet": (word, False), "people": (each(dict), False), "props": (each(dict), False),
         "contacts": (each(dict), False), "pours": (each(dict), False), "push": (size, False), "picture": (lambda v: isinstance(v, list), False),
         "camera": (lambda v: True, False), "fixed": (lambda v: True, False), "note": (word, False)}
PERSON = {"name": (word, True), "h": (size, True), "w": (size, True), "d": (size, True), "head": (nums(2), True), "at": (nums(2), False),
          "on": (word, False), "faces": (num, True), "show": (lambda v: v in SEEN, False), "hands": (each(dict), False), "shade": (num, False),
          "pose": (lambda v: v in ("stand", "sit"), False), "hair": (lambda v: num(v) and v >= 0, False),
          "lean": (lambda v: num(v) and 0 <= v <= 30, False)}
PROP = {"name": (word, True), "w": (size, True), "h": (size, True), "d": (size, True), "at": (nums(3), True), "on": (word, False),
        "held": (lambda v: isinstance(v, bool), False), "show": (lambda v: v == "side", False), "axis": (num, False), "spout": (nums(3), False),
        "round": (lambda v: v in ("pot", "cup"), False), "body_h": (size, False), "shade": (num, False)}
HAND = {"at": (nums(3), True), "on": (word, False), "elbow": (nums(3), False)}
CONTACT = {"a": (word, True), "b": (word, True), "reach": (lambda v: num(v) and v >= 0, False), "by": (word, False)}
POUR = {"from": (word, True), "into": (word, True)}


def shape(d, rules, where):
    out = ["%s: '%s' isn't a word this tool knows. Known: %s" % (where, k, ", ".join(sorted(rules))) for k in d if k not in rules]
    for k, (ok, needed) in rules.items():
        if k not in d:
            if needed:
                out.append("%s: '%s' is missing" % (where, k))
        elif not ok(d[k]):
            out.append("%s: '%s' has a value that can't be right: %s" % (where, k, json.dumps(d[k])[:60]))
    return out


def scene_faults(s):
    if not isinstance(s, dict):
        return ["the scene isn't a set of named values"]
    out = shape(s, SCENE, "scene")
    if out:
        return out
    if not s.get("people") and not s.get("props"):
        return ["the scene has no people and no props, so there is nothing to check"]
    names = []
    for p in s.get("people", []):
        out += shape(p, PERSON, "person " + str(p.get("name", "?")))
        names.append(p.get("name"))
        for h in p.get("hands", []) if isinstance(p.get("hands", []), list) else []:
            out += shape(h, HAND, "a hand of " + str(p.get("name", "?")))
        if len(p.get("hands", [])) > 2:
            out.append("person %s has %d hands" % (p.get("name"), len(p["hands"])))
        if p.get("pose") == "sit" and not p.get("on"):
            out.append("person %s sits, but 'on' doesn't name a seat" % p.get("name"))
    for p in s.get("props", []):
        out += shape(p, PROP, "prop " + str(p.get("name", "?")))
        names.append(p.get("name"))
        if p.get("show") and "axis" not in p:
            out.append("prop %s: 'show' needs 'axis'" % p.get("name"))
    out += ["two things are both called %s" % n for n in sorted({n for n in names if n and names.count(n) > 1})]
    for c in s.get("contacts", []):
        out += shape(c, CONTACT, "contact")
    for r in s.get("picture", []):
        if not (isinstance(r, list) and len(r) == 3 and r[1] in ("left of", "right of")):
            out.append("picture: write [thing, 'left of' or 'right of', thing], not %s" % json.dumps(r)[:60])
    props = {p.get("name"): p for p in s.get("props", [])}
    for f in s.get("pours", []):
        out += shape(f, POUR, "pour")
        if f.get("from") not in props or f.get("into") not in props or "spout" not in props.get(f.get("from"), {}):
            out.append("pour: both things must be props, and '%s' needs a 'spout'" % f.get("from"))
    return out


def room_faults(r):
    out = ["the room file has no '%s'" % k for k in ("plate", "size", "views", "floor", "fixed", "landmarks") if k not in r]
    if out:
        return out
    if len(r["landmarks"]) < 6 and not (r["plate"].endswith("_blockout.png") and not r["landmarks"]):      # nothing is painted yet, so there is nothing to match
        out.append("the room has %d landmarks, and needs at least 6" % len(r["landmarks"]))
    if "camera" not in r:
        out.append("the room has no camera yet. Run: frame tool stage solve")
    for n, b in r["fixed"].items():
        if any(k not in b or b[k][0] >= b[k][1] for k in "xyz"):
            out.append("the fixed %s needs x, y and z, each from low to high" % n)
    return out


def crown(p):
    """Top of the head above whatever holds the person up."""
    return p["h"] * (SIT if p.get("pose") == "sit" else 1)


def shoulder(p):
    return p["h"] * (SIT_SHOULDER if p.get("pose") == "sit" else SHOULDER)


def joints(p, base):
    """Both shoulder joints. They sit out to the sides of the way the person faces, so someone in profile has one nearer the camera.
    `lean` is how far, in cm, the shoulders come forward."""
    a, out, fwd = math.radians(p["faces"]), p["w"] * 0.4, p.get("lean", 0)
    x, z = p["at"][0] + math.sin(a) * fwd, p["at"][1] + math.cos(a) * fwd
    return [(x + s * out * math.cos(a), base + shoulder(p), z - s * out * math.sin(a)) for s in (1, -1)]


def arms(p, base):
    """Each hand with the shoulder joint it belongs to. Two hands never share one."""
    j, h = joints(p, base), p.get("hands", [])
    if len(h) < 2:
        return [(q, min(j, key=lambda s: math.dist(s, q["at"]))) for q in h]
    return min(([(h[0], a), (h[1], b)] for a, b in (j, j[::-1])), key=lambda t: max(math.dist(s, q["at"]) for q, s in t))


def hand_sides(p):
    """Which side of the picture each drawn arm hangs from: 1 is right. Two hands never share a shoulder."""
    xs = [h["at"][0] for h in p.get("hands", [])]
    if len(xs) == 2 and xs[0] != xs[1]:
        return [1, -1] if xs[0] > xs[1] else [-1, 1]
    return [1 if (x >= p["at"][0]) ^ (i > 0) else -1 for i, x in enumerate(xs)]


def solve(room):
    """The camera that best explains the landmarks. Assumes the plate is uncropped, so the lens points through its middle."""
    import numpy as np
    W, H = room["size"]
    pts = np.array([q for _, q, _ in room["landmarks"]], float)
    got = np.array([px for _, _, px in room["landmarks"]], float)
    if len(pts) < 6 or np.ptp(pts[:, 2]) < 20 or np.ptp(pts[:, 0]) < 20 or np.ptp(pts[:, 1]) < 10:
        sys.exit("Stopped: give at least 6 landmarks, spread left to right, high to low, and at two depths 20 cm apart or more.")

    def miss(v, keep=slice(None)):
        x, y, z, f, hor = v
        k = f / np.maximum(z - pts[keep, 2], 1)
        return np.concatenate([W / 2 + k * (pts[keep, 0] - x) - got[keep, 0], hor + k * (y - pts[keep, 1]) - got[keep, 1]])

    def fit(keep=slice(None)):
        best = None
        for f0 in (0.7 * W, 1.2 * W, 2 * W):
            for back in (200, 450, 900):
                v = np.array([pts[:, 0].mean(), 150, pts[:, 2].max() + back, f0, H * 0.35])
                damp, e = 1.0, miss(v, keep)
                for _ in range(300):
                    step = np.maximum(np.abs(v) * 1e-5, 1e-4)
                    J = np.stack([(miss(v + np.eye(5)[i] * step[i], keep) - e) / step[i] for i in range(5)], 1)
                    A = J.T @ J
                    d = np.linalg.solve(A + damp * np.diag(np.diag(A) + 1e-9), -J.T @ e)
                    e2 = miss(v + d, keep)
                    if e2 @ e2 < e @ e and v[2] + d[2] > pts[:, 2].max() + 20 and v[3] + d[3] > 0:
                        v, e, damp = v + d, e2, damp / 3
                    else:
                        damp *= 4
                        if damp > 1e12:
                            break
                if best is None or e @ e < best[1]:
                    best = (v, e @ e)
        return best[0]
    v = fit()
    depth = [fit([j for j in range(len(pts)) if j != i])[2] for i in range(len(pts))]
    cam = {"x": v[0], "y": v[1], "z": v[2], "f": v[3], "cx": W / 2, "horizon": v[4]}
    return {k: round(float(q), 1) for k, q in cam.items()}, (min(depth), max(depth))


def project(room, p, view="full"):
    c, v = room["camera"], room["views"][view]
    k = c["f"] / (c["z"] - p[2])
    zoom = room["size"][0] / (v[2] - v[0])
    return ((c["cx"] + k * (p[0] - c["x"]) - v[0]) * zoom, (c["horizon"] + k * (c["y"] - p[1]) - v[1]) * zoom, k * zoom)


def box_of(t):
    x, y, z = t["at"]
    return {"x": [x - t["w"] / 2, x + t["w"] / 2], "y": [y, y + t["h"]], "z": [z - t["d"] / 2, z + t["d"] / 2]}


def gap(a, b):
    """Real distance between two boxes, 0 when they touch or overlap."""
    return math.sqrt(sum(max(0, a[k][0] - b[k][1], b[k][0] - a[k][1]) ** 2 for k in "xyz"))


def overlap(a, b, slack=1):
    return all(min(a[k][1], b[k][1]) - max(a[k][0], b[k][0]) > slack for k in "xyz")


def lap_of(p, base):
    """The top of a seated person's thighs, as a place things can rest. The same thighs `draw` paints."""
    a, (x, z), side = math.radians(p["faces"]), p["at"], p["w"] * 0.2 + p["h"] * 0.025
    kx, kz = x + math.sin(a) * p["h"] * 0.25, z + math.cos(a) * p["h"] * 0.25
    ax, az = abs(math.cos(a)) * side, abs(math.sin(a)) * side
    return {"x": [min(x, kx) - ax, max(x, kx) + ax], "y": [base, base + p["h"] * 0.075], "z": [min(z, kz) - az, max(z, kz) + az]}


def turn(room, at, yaw):
    """Degrees between where something points and the line to the camera. 0 faces us, 180 faces away."""
    to_cam = math.degrees(math.atan2(room["camera"]["x"] - at[0], room["camera"]["z"] - at[1]))
    return abs((yaw - to_cam + 180) % 360 - 180)


def face_seen(deg):
    for top, name in ((30, "face"), (60, "three-quarter"), (110, "profile"), (150, "lost profile")):
        if deg <= top:
            return name
    return "back"


def base_of(p, scene, room):
    """Height of what holds a person up: the floor, a prop, or something built in, like a bench."""
    if not p.get("on"):
        return 0
    if p["on"] in room["fixed"]:
        return room["fixed"][p["on"]]["y"][1]
    return next((q["at"][1] + q["h"] for q in scene.get("props", []) if q["name"] == p["on"]), None)


def arm_through_head(p, a, hand, q, qbase):
    """How deep a straight arm cuts into someone's head, and how far a bent elbow could go round it."""
    c = (q["at"][0], qbase + crown(q) - q["head"][1] / 2, q["at"][1])
    ab = [hand[i] - a[i] for i in range(3)]
    n = sum(v * v for v in ab) or 1
    t = max(0, min(1, sum((c[i] - a[i]) * ab[i] for i in range(3)) / n))
    miss = math.dist(c, [a[i] + ab[i] * t for i in range(3)])
    cut = (q["head"][0] + q["head"][1]) / 4 + p["h"] * 0.025 - miss
    return cut, math.sqrt(max(0, (p["h"] * ARM) ** 2 - n)) / 2


def seg_miss(a, b, c):
    ab = [b[i] - a[i] for i in range(3)]
    t = max(0, min(1, sum((c[i] - a[i]) * ab[i] for i in range(3)) / (sum(v * v for v in ab) or 1)))
    return math.dist(c, [a[i] + ab[i] * t for i in range(3)])


def bent_arm(p, a, h, others):
    """Faults in an arm whose elbow is given: bones too long or short, or passing through a head."""
    out = []
    for what, q, w, share in (("upper arm", a, h["elbow"], UPPER), ("forearm", h["elbow"], h["at"], FORE)):
        got, want = math.dist(q, w), p["h"] * share
        if abs(got - want) > want * BONE_OFF:
            out.append("%s's %s is %.0f cm with that elbow, but should be about %.0f" % (p["name"], what, got, want))
    for q, qbase in others:
        c = (q["at"][0], qbase + crown(q) - q["head"][1] / 2, q["at"][1])
        cut = (q["head"][0] + q["head"][1]) / 4 + p["h"] * 0.025 - min(seg_miss(a, h["elbow"], c), seg_miss(h["elbow"], h["at"], c))
        if cut > 0:
            out.append("%s's arm passes %.0f cm into %s's head even with that elbow" % (p["name"], cut, q["name"]))
    return out


def check(scene, room, canon):
    bad, note = [], []
    fixed, props = room["fixed"], {p["name"]: p for p in scene.get("props", [])}
    boxes = dict(fixed, **{n: box_of(p) for n, p in props.items() if n not in fixed})
    for n in list(props) + [p["name"] for p in scene.get("people", [])]:
        if n in fixed:
            bad.append("%s is part of the room and can't be placed or moved by a scene" % n)
    if "camera" in scene or "fixed" in scene:
        bad.append("the camera and the fixed things belong to the room file, not the scene")

    for t in list(props.values()) + scene.get("people", []):
        for k in ("w", "h"):
            want = canon.get(t["name"], {}).get(k)
            if want and abs(t[k] - want) > want * CANON_OFF:
                bad.append("%s is %g cm %s, the story says %g" % (t["name"], t[k], "wide" if k == "w" else "tall", want))

    bodies, laps = {}, {}
    for p in scene.get("people", []):
        n = p["name"]
        if not p.get("at"):
            bad.append("%s shows in the picture but has no place to stand" % n)
            continue
        base = base_of(p, scene, room)
        if base is None:
            bad.append("%s stands on %s, which isn't in the scene" % (n, p["on"]))
            continue
        x, z = p["at"]
        b = bodies[n] = {"x": [x - p["w"] / 2, x + p["w"] / 2], "y": [base, base + crown(p)], "z": [z - p["d"] / 2, z + p["d"] / 2]}
        if p.get("pose") == "sit":
            laps[n + "'s lap"] = lap_of(p, base)
        seat = fixed.get(p.get("on"))
        if seat and not (seat["x"][0] <= x <= seat["x"][1] and seat["z"][0] <= z <= seat["z"][1]):
            bad.append("%s's middle is past the edge of the %s" % (n, p["on"]))
        for k, v in (("x", x), ("z", z)):
            if not seat and not room["floor"][k][0] <= v <= room["floor"][k][1]:
                bad.append("%s stands off the open floor (%s = %g)" % (n, k, v))
        for f, fb in fixed.items():
            if overlap(b, fb):
                bad.append("%s's body is inside the %s" % (n, f))
        seen = face_seen(turn(room, p["at"], p["faces"]))
        if p.get("show") and p["show"] != seen:
            bad.append("%s should show %s, but from this camera we see %s (%d degrees)" % (n, p["show"], seen, turn(room, p["at"], p["faces"])))
        for h, joint in arms(p, base):
            hx, hy, hz = h["at"]
            far, arm = math.dist(joint, h["at"]), p["h"] * ARM
            if far > arm:
                bad.append("%s's hand is %.0f cm from the shoulder, but the arm is about %.0f" % (n, far, arm))
            on = h.get("on")
            if not on:
                bad.append("%s's hand hovers with nothing to rest on or hold" % n)
            elif on in boxes or on in laps:
                d = gap({"x": [hx, hx], "y": [hy, hy], "z": [hz, hz]}, boxes.get(on) or laps[on])
                if d > TOUCH:
                    bad.append("%s's hand is %.0f cm away from the %s it should touch" % (n, d, on))
            elif on not in bodies and on not in [q["name"] for q in scene["people"]]:
                bad.append("%s's hand rests on %s, which isn't in the scene" % (n, on))
    names = list(bodies)
    for i, a in enumerate(names):
        for b in names[i + 1:]:
            if overlap(bodies[a], bodies[b]):
                bad.append("%s and %s stand in the same place" % (a, b))

    for p in scene.get("people", []):
        for h, joint in arms(p, base_of(p, scene, room)) if p["name"] in bodies else []:
            if h.get("elbow"):
                bad += bent_arm(p, joint, h, [(q, base_of(q, scene, room)) for q in scene["people"] if q is not p and q["name"] in bodies])
        for q in scene.get("people", []):
            if p is q or p["name"] not in bodies or q["name"] not in bodies:
                continue
            for h, joint in arms(p, base_of(p, scene, room)):
                if h.get("elbow"):
                    continue
                cut, room_to_bend = arm_through_head(p, joint, h["at"], q, base_of(q, scene, room))
                if cut > room_to_bend:
                    bad.append("%s's arm would have to pass through %s's head" % (p["name"], q["name"]))
                elif cut > 0:
                    note.append("a straight arm from %s cuts %.0f cm into %s's head; the elbow must bend round it, so say so in the prompt" % (p["name"], cut, q["name"]))

    held = {h.get("on") for p in scene.get("people", []) for h in p.get("hands", [])}
    for n, p in props.items():
        if n in fixed:
            continue
        if p.get("held"):
            if n not in held:
                bad.append("%s is held, but no hand is on it" % n)
        elif p.get("on") == "floor":
            if abs(p["at"][1]) > 1:
                bad.append("%s floats %.0f cm above the floor" % (n, p["at"][1]))
        elif p.get("on") in boxes or p.get("on") in laps:
            s = boxes.get(p["on"]) or laps[p["on"]]
            if abs(p["at"][1] - s["y"][1]) > 1:
                bad.append("%s is %.0f cm off the top of the %s" % (n, abs(p["at"][1] - s["y"][1]), p["on"]))
            if not (s["x"][0] <= p["at"][0] <= s["x"][1] and s["z"][0] <= p["at"][2] <= s["z"][1]):
                bad.append("%s's middle is past the edge of the %s, so it would fall" % (n, p["on"]))
        else:
            bad.append("nothing holds %s up" % n)
        if p.get("show") == "side":
            t = turn(room, (p["at"][0], p["at"][2]), p["axis"])
            t = min(t, 180 - t)
            if t < 55:
                bad.append("%s should be seen from the side, but it points within %d degrees of the camera" % (n, t))
    solid = [n for n in props if n not in fixed]
    for a in solid:
        for f, fb in fixed.items():
            if overlap(boxes[a], fb, 0.5):
                bad.append("%s is partly inside the %s" % (a, f))
    for i, a in enumerate(solid):
        for b in solid[i + 1:]:
            if overlap(boxes[a], boxes[b]):
                bad.append("%s and %s overlap" % (a, b))

    for c in scene.get("contacts", []):
        if c["a"] not in boxes or c["b"] not in boxes:
            bad.append("contact %s to %s names something that isn't here" % (c["a"], c["b"]))
            continue
        d = gap(boxes[c["a"]], boxes[c["b"]])
        if d > c.get("reach", 0) + TOUCH:
            bad.append("%s can't touch %s: %.0f cm apart in the room, and it can move %g (%s)" % (c["a"], c["b"], d, c.get("reach", 0), c.get("by", "no cause given")))
    for f in scene.get("pours", []):
        sx, sy, sz = props[f["from"]]["spout"]
        cup = boxes[f["into"]]
        if sy < cup["y"][1] or not (cup["x"][0] <= sx <= cup["x"][1] and cup["z"][0] <= sz <= cup["z"][1]):
            bad.append("the pour from %s would miss %s" % (f["from"], f["into"]))
    if scene.get("push", 1) > PUSH_MAX:
        bad.append("the push enlarges the plate %.1f times, over %.1f, so the generator must invent detail" % (scene["push"], PUSH_MAX))

    def middle(n):
        b = boxes.get(n) or bodies.get(n)
        return b and project(room, [sum(b[k]) / 2 for k in "xyz"], scene.get("view", "full"))[0]
    for a, how, b in scene.get("picture", []):
        pa, pb = middle(a), middle(b)
        if pa is None or pb is None:
            bad.append("picture check %s and %s: one isn't here" % (a, b))
            continue
        d = (pa - pb) * (1 if how == "right of" else -1)
        if d < 0.03 * room["size"][0]:
            bad.append("%s should show %s %s, but they line up from this camera (%+.0f px)" % (a, how, b, d))
    return bad, sorted(set(note))


def sizes(scene, room):
    out, view = {}, scene.get("view", "full")
    for p in scene.get("people", []):
        base = base_of(p, scene, room) if p.get("at") else None
        if base is None:
            continue
        x, z = p["at"]
        px, top, k = project(room, [x, base + crown(p) + p.get("hair", 0), z], view)
        # Painted heads include their hair, so its thickness is added when the scene gives it.
        out[p["name"]] = {"head.w": (p["head"][0] + 2 * p.get("hair", 0)) * k, "head.h": (p["head"][1] + p.get("hair", 0)) * k, "crown.y": top, "middle.x": px}
    for p in scene.get("props", []):
        px, top, k = project(room, [p["at"][0], p["at"][1] + p["h"], p["at"][2]], view)
        out[p["name"]] = {"w": p["w"] * k, "h": p["h"] * k, "top.y": top, "middle.x": px}
    return out


def same_camera(scene, room, image):
    """Share of the picture whose edges still sit where the plate has them. Figures cover part of it."""
    import cv2
    import numpy as np
    W, H = 896, round(896 * room["size"][1] / room["size"][0])
    v = room["views"][scene.get("view", "full")]
    got = cv2.imread(image, 0)
    if got is None:
        sys.exit("Can't read %s" % image)
    plate = cv2.imread(os.path.join(ROOT, room["plate"]), 0)[v[1]:v[3], v[0]:v[2]]

    def edges(img):
        img = cv2.GaussianBlur(cv2.resize(img, (W, H), interpolation=cv2.INTER_AREA).astype(np.float32), (0, 0), 1.5)
        return cv2.magnitude(cv2.Sobel(img, cv2.CV_32F, 1, 0), cv2.Sobel(img, cv2.CV_32F, 0, 1))
    a, b, hits, n = edges(plate), edges(got), 0, 0
    for y in range(0, H - 55, 56):
        for x in range(0, W - 55, 56):
            p, q = a[y:y + 56, x:x + 56].ravel(), b[y:y + 56, x:x + 56].ravel()
            n += 1
            hits += p.std() > 0 and q.std() > 0 and np.corrcoef(p, q)[0, 1] > 0.5
    return hits / n


def check_room(room):
    rows = []
    for name, p, want in room["landmarks"]:
        x, y, _ = project(room, p)
        rows.append((name, math.hypot(x - want[0], y - want[1])))
    return rows


def draw(scene, room, out, plain):
    """Grey figures in the real room, clean enough to send: no outlines, labels or direction marks to copy."""
    import cv2
    import numpy as np
    W, H = room["size"]
    v, view = room["views"][scene.get("view", "full")], scene.get("view", "full")
    if plain:
        img = np.zeros((H, W, 3), np.uint8)                       # the grey room is drawn below
    else:
        img = cv2.resize(cv2.imread(os.path.join(ROOT, room["plate"]))[v[1]:v[3], v[0]:v[2]], (W, H), interpolation=cv2.INTER_LANCZOS4)
    P = lambda *p: tuple(int(round(a)) for a in project(room, p, view)[:2])
    K = lambda x, z: project(room, [x, 0, z], view)[2]
    AA = cv2.LINE_AA

    def box(b, shade):
        (x0, x1), (y0, y1), (z0, z1) = b["x"], b["y"], b["z"]
        cv2.rectangle(img, P(x0, y1, z0), P(x1, y0, z0), (shade,) * 3, -1)
        cv2.fillPoly(img, [np.array([P(x0, y1, z0), P(x1, y1, z0), P(x1, y1, z1), P(x0, y1, z1)])], (min(255, shade + 20),) * 3, AA)
        cv2.rectangle(img, P(x0, y1, z1), P(x1, y0, z1), (shade,) * 3, -1)

    def prop(p):
        (x, y, z), k = p["at"], K(p["at"][0], p["at"][2])
        shade = p.get("shade", 95)
        if not p.get("round"):
            return box(box_of(p), shade)
        h, c = p.get("body_h", p["h"]), (shade,) * 3
        cx, cy = P(x, y + h / 2, z)
        if p.get("spout"):
            cv2.line(img, P(x + math.copysign(p["w"] * 0.35, p["spout"][0] - x), y + h * 0.4, z), P(*p["spout"]), c, max(4, int(2.2 * k)), AA)
        if p["round"] == "cup":
            r = p["w"] / 2
            pts = [P(x - r, y + h, z), P(x + r, y + h, z), P(x + r * 0.85, y + h * 0.35, z), P(x + r * 0.45, y, z), P(x - r * 0.45, y, z), P(x - r * 0.85, y + h * 0.35, z)]
            cv2.fillPoly(img, [np.array(pts)], c, AA)
            cv2.ellipse(img, P(x, y + h, z), (int(r * k), max(2, int(r * k * 0.18))), 0, 0, 360, (max(0, shade - 45),) * 3, -1, AA)
        else:
            cv2.ellipse(img, (cx, cy), (int(p["w"] * k / 2), int(h * k / 2)), 0, 0, 360, c, -1, AA)
        if p["h"] > h:
            cv2.ellipse(img, P(x, y + h * 0.85, z), (int(p["w"] * k * 0.33), int((p["h"] - h * 0.85) * k)), 0, 180, 360, c, max(3, int(1.4 * k)), AA)

    lost = ["%s is on %s" % (p["name"], p["on"]) for p in scene.get("people", []) if p.get("at") and base_of(p, scene, room) is None]
    if lost:
        sys.exit("Stopped: %s, which isn't in the scene" % "; ".join(lost))

    def person(p):
        base, (x, z), k, (hw, hh) = base_of(p, scene, room) or 0, p["at"], K(*p["at"]), p["head"]
        c, sh, r = (p.get("shade", 150),) * 3, base + shoulder(p), p["w"] * 0.4
        cv2.line(img, P(x, sh - 2, z), P(x, base + crown(p) - hh * 0.6, z), c, max(4, int(hw * 0.55 * k)), AA)
        pts = [P(x - r, sh, z), P(x - r * 0.4, sh + p["h"] * 0.03, z), P(x + r * 0.4, sh + p["h"] * 0.03, z), P(x + r, sh, z), P(x + p["w"] * 0.36, base, z), P(x - p["w"] * 0.36, base, z)]
        cv2.fillPoly(img, [np.array(pts)], c, AA)
        cv2.ellipse(img, P(x, base + crown(p) - hh / 2, z), (int(hw * k / 2), int(hh * k / 2)), 0, 0, 360, c, -1, AA)

    def limb(p, pts, tone):
        c = (p.get("shade", 150) + tone,) * 3
        for q, w in zip(pts, pts[1:]):
            cv2.line(img, P(*q), P(*w), c, max(5, int(p["h"] * 0.05 * K(q[0], q[2]))), AA)

    if plain:
        what, tone = seen_by(room)
        img = cv2.resize(cv2.cvtColor(tone, cv2.COLOR_GRAY2BGR)[v[1]:v[3], v[0]:v[2]], (W, H), interpolation=cv2.INTER_LINEAR)
    jobs = [(p["at"][2], lambda p=p: prop(p)) for p in scene.get("props", [])]
    for p in scene.get("people", []):
        if not p.get("at"):
            continue
        (x, z), sh = p["at"], (base_of(p, scene, room) or 0) + shoulder(p)
        r = p["w"] * 0.4
        jobs.append((z, lambda p=p: person(p)))
        if p.get("pose") == "sit":
            a, seat = math.radians(p["faces"]), base_of(p, scene, room) or 0
            for s in (-1, 1):
                hip = [x + s * p["w"] * 0.2 * math.cos(a), seat + p["h"] * 0.05, z - s * p["w"] * 0.2 * math.sin(a)]
                knee = [hip[0] + math.sin(a) * p["h"] * 0.25, hip[1], hip[2] + math.cos(a) * p["h"] * 0.25]
                jobs.append((knee[2], lambda p=p, q=hip, w=knee: limb(p, [q, w, [w[0], 0, w[2]]], -8)))
        used, sides = 0, hand_sides(p)
        for h, side in zip(p.get("hands", []), sides):
            used += 1
            a = [x + side * r, sh, z]
            pts = [a] + ([h["elbow"]] if h.get("elbow") else []) + [h["at"]]
            # An arm on the far side of the body is drawn before it, so the body hides it.
            for q, w in zip(pts, pts[1:]):
                jobs.append(((q[2] + w[2]) / 2, lambda p=p, q=q, w=w: limb(p, [q, w], -15)))
            jobs.append((h["at"][2] + 2, lambda p=p, h=h: cv2.circle(img, P(*h["at"]), int(p["h"] * 0.03 * K(h["at"][0], h["at"][2])), (p.get("shade", 150) + 15,) * 3, -1, AA)))
        if used == 1:
            jobs.append((z + 1, lambda p=p, x=x, sh=sh, z=z, r=r, s=(-1 if p["hands"][0]["at"][0] >= x else 1): limb(p, [[x + s * r, sh, z], [x + s * r * 1.15, sh - p["h"] * 0.38, z]], -15)))
    if "place" in room and (plain or room["plate"].endswith("_blockout.png")):  # built-in things nearer than a person hide them; a painted plate can't be cut up like this
        what, grey = seen_by(room)
        cut = lambda a: cv2.resize(a[v[1]:v[3], v[0]:v[2]], (W, H), interpolation=cv2.INTER_NEAREST)
        what, grey = cut(what), cut(grey)
        for i, b in enumerate(room["fixed"].values()):
            if (what == i).any() and any(b["z"][0] > z for z, _ in jobs):
                jobs.append((b["z"][0], lambda i=i: img.__setitem__(what == i, grey[what == i][:, None])))
    for _, job in sorted(jobs, key=lambda t: t[0]):
        job()
    cv2.imwrite(out, img)


def seen_by(room):
    """What the camera sees at every pixel of the plate: which fixed thing (-1 for none), and its grey shade."""
    import numpy as np
    W, H = room["size"]
    c = room["camera"]
    ray = {"x": (np.arange(W) - c["cx"]) / c["f"], "y": (c["horizon"] - np.arange(H)) / c["f"], "z": np.array([-1.0])}
    near = np.full((H, W), np.inf)
    what, tone = np.full((H, W), -1, np.int16), np.full((H, W), 96, np.uint8)
    for i, (n, b) in enumerate(room["fixed"].items()):
        if all(b[k][0] < c[k] < b[k][1] for k in "xyz"):
            sys.exit("Stopped: the camera is inside the %s" % n)
        span = {}
        for k in "xyz":                                          # when each line of sight enters and leaves the box, axis by axis
            d = np.where(np.abs(ray[k]) < 1e-9, 1e-9, ray[k])
            a, z = (b[k][0] - c[k]) / d, (b[k][1] - c[k]) / d
            span[k] = np.minimum(a, z), np.maximum(a, z)
        side, level, front = span["x"][0][None, :], span["y"][0][:, None], span["z"][0][0]
        t = np.maximum(np.maximum(side, level), front)
        hit = (t < np.minimum(np.minimum(span["x"][1][None, :], span["y"][1][:, None]), span["z"][1][0])) & (t > 1) & (t < near)
        s = b.get("shade", 150)
        shade = np.where(t == front, s, np.where(t == level, min(255, s + 30) if c["y"] > b["y"][1] else max(0, s - 40), max(0, s - 20)))
        near[hit], what[hit], tone[hit] = t[hit], i, shade[hit]
    return what, tone


def blockout(room, out):
    """The room's fixed things as plain grey boxes, seen by its camera."""
    import cv2
    cv2.imwrite(out, cv2.cvtColor(seen_by(room)[1], cv2.COLOR_GRAY2BGR))


def shares(room):
    """How much of the picture each fixed thing takes up, leaving out the ones that don't show."""
    what = seen_by(room)[0]
    got = {n: float((what == i).mean()) for i, n in enumerate(room["fixed"])}
    return {n: v for n, v in got.items() if v > 0.0005}


def show_place(path, out):
    """Every view of one place, from its one plan."""
    import cv2
    import numpy as np
    name, folder, bad, tiles = os.path.splitext(os.path.basename(path))[0], os.path.join(ROOT, "previz", "rooms"), 0, []
    load(path)
    for f in sorted(os.listdir(folder)):
        raw = load(os.path.join(folder, f)) if f.endswith(".json") else {}
        if raw.get("place", load(os.path.join(folder, raw["same_as"] + ".json")).get("place") if "same_as" in raw else None) != name:
            continue
        room = load_room(os.path.join(folder, f))
        faults = room_faults(room) or ["%s is %.0f px off" % r for r in check_room(room) if r[1] > ROOM_PX]
        bad += bool(faults)
        print("%s: %s" % (f[:-5], "; ".join(faults) or ", ".join("%s %.1f%%" % (n, v * 100) for n, v in sorted(shares(room).items(), key=lambda t: -t[1]))))
        if not faults:
            tile = cv2.resize(cv2.cvtColor(seen_by(room)[1], cv2.COLOR_GRAY2BGR), (896, round(896 * room["size"][1] / room["size"][0])), interpolation=cv2.INTER_AREA)
            tiles.append(cv2.putText(tile, f[:-5], (12, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.8, (0, 200, 255), 2, cv2.LINE_AA))
    if not tiles and not bad:
        print("No room file uses this place")
        return 1
    if out and tiles:
        cv2.imwrite(out, np.vstack(tiles))
    return int(bool(bad))


def compare(scene, room, image, out):
    """Draws the plan's outline over a result, and says how far each part of the room moved."""
    import cv2
    import numpy as np
    W, H = room["size"]
    v = room["views"][scene.get("view", "full")]
    got = cv2.imread(image)
    if got is None:
        sys.exit("Can't read %s" % image)
    if abs(got.shape[1] / got.shape[0] - W / H) > 0.01:
        print("Stopped: the picture is %dx%d, a different shape from the plate" % (got.shape[1], got.shape[0]))
        return 2
    got = cv2.resize(got, (W, H), interpolation=cv2.INTER_CUBIC)
    plate = cv2.resize(cv2.imread(os.path.join(ROOT, room["plate"]))[v[1]:v[3], v[0]:v[2]], (W, H), interpolation=cv2.INTER_LANCZOS4)
    draw(scene, room, out, False)
    plan = (np.abs(cv2.imread(out).astype(int) - plate).sum(2) > 30).astype(np.uint8) * 255
    g = lambda i: cv2.GaussianBlur(cv2.cvtColor(i, cv2.COLOR_BGR2GRAY), (0, 0), 2)
    a, b, sx, sy, moved, seen = g(plate), g(got), W // 8, H // 6, 0, 0
    for r in range(6):
        for c in range(8):
            x, y = c * sx, r * sy
            t = a[y:y + sy, x:x + sx]
            if (plan[y:y + sy, x:x + sx] > 0).mean() > 0.05 or t.std() < 6:
                continue
            x0, y0 = max(0, x - 60), max(0, y - 60)
            q = cv2.matchTemplate(b[y0:y + sy + 60, x0:x + sx + 60], t, cv2.TM_CCOEFF_NORMED)
            _, score, _, at = cv2.minMaxLoc(q)
            seen += 1
            off = math.hypot(at[0] + x0 - x, at[1] + y0 - y)
            if score < 0.6 or off > ROOM_PX:
                moved += 1
                print("  x %d, y %d: the room changed, or something stands there that the plan doesn't have (match %.2f, shift %.0f px)" % (x + sx // 2, y + sy // 2, score, off))
                cv2.rectangle(got, (x + 3, y + 3), (x + sx - 3, y + sy - 3), (0, 0, 255), 3)
    edge = cv2.dilate(cv2.Canny(cv2.GaussianBlur(plan, (0, 0), 2), 50, 150), np.ones((3, 3)))
    got[edge > 0] = (0, 255, 255)
    cv2.imwrite(out, got)
    print("%d of %d parts of the room that the plan leaves clear look different. Yellow is the plan, red is what differs: %s" % (moved, seen, out))
    return int(moved > 0 or seen == 0)


def main(a):
    if len(a) < 2 or a[0] not in ("room", "blockout", "place", "solve", "check", "sizes", "measure", "draw", "compare") or len(a) < {"draw": 3, "blockout": 3, "compare": 4}.get(a[0], 2):
        print(__doc__)
        return 2
    if a[0] == "place":
        return show_place(a[1], a[2] if len(a) > 2 else None)
    if a[0] in ("room", "solve", "blockout"):
        room = load_room(a[1])
        faults = [f for f in room_faults(room) if a[0] != "solve" or "no camera" not in f]
        if faults:
            sys.exit("Stopped: the room file has mistakes.\n" + "\n".join("  - " + f for f in faults))
        if a[0] == "blockout":
            blockout(room, a[2])
            return 0
        if a[0] == "solve":
            room["camera"], (near, far) = solve(room)
            print('"camera": %s' % json.dumps(room["camera"]))
            print("Leaving out any one landmark puts the camera %.0f to %.0f cm away%s" % (near, far, "" if far < 1.25 * near else ". That is unsteady: add landmarks at other depths before trusting it"))
        rows = check_room(room)
        for n, d in rows:
            print("%-40s %5.1f px  %s" % (n, d, "ok" if d <= ROOM_PX else "OFF"))
        return int(any(d > ROOM_PX for _, d in rows))
    scene, room = load_scene(a[1])
    if any(d > ROOM_PX for _, d in check_room(room)):
        print("Stopped: the room file doesn't match its plate. Run: frame tool stage room")
        return 1
    if a[0] == "check":
        bad, note = check(scene, room, known_sizes())
        print("\n".join("WARN  " + n for n in note) + ("\n" if note else ""), end="")
        print("\n".join("FAIL  " + b for b in bad) or "No fault found by the math. The blind review and the user still decide.")
        return int(bool(bad))
    exp = sizes(scene, room)
    if a[0] == "sizes":
        for n, d in exp.items():
            print("%-12s %s" % (n, "  ".join("%s %.0f" % t for t in d.items())))
        return 0
    if a[0] == "measure":
        if len(a) < 4 or "=" in a[2]:
            print("Usage: frame tool stage measure SCENE.json IMAGE name.part=pixels")
            return 2
        wrong = [b for b in check(scene, room, known_sizes())[0] if "the story says" in b]
        if wrong:
            print("Stopped: the scene file disagrees with the story's sizes, so its sizes can't be used. " + "; ".join(wrong))
            return 2
        share = same_camera(scene, room, a[2])
        if share < SAME_ROOM:
            print("Stopped: only %.0f%% of this picture lines up with the plate, so it uses another camera or another room.\n"
                  "These sizes don't apply. Estimate from something of known size in the picture instead." % (share * 100))
            return 2
        off = 0
        for arg in a[3:]:
            try:
                key, got = arg.split("=")
                n, part = key.split(".", 1)
                want, got = exp[n][part], float(got)
                if not want:
                    sys.exit("Stopped: '%s' sits on the picture's edge here, so it can't be compared. Measure another part" % key)
            except (ValueError, KeyError):
                sys.exit("Stopped: can't use '%s'. Write name.part=pixels, with one of: %s" % (arg, ", ".join("%s.%s" % (n, q) for n in exp for q in exp[n])))
            r = float(got) / want
            wrong = abs(r - 1) > SIZE_OFF
            off += wrong
            print("%-14s drawn %4s px, room says %4.0f, %.2f times  %s" % (key, got, want, r, "WRONG SIZE" if wrong else "ok"))
        return int(bool(off))
    if a[0] == "compare":
        return compare(scene, room, a[2], a[3])
    draw(scene, room, a[2], "--plain" in a)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
