#!/usr/bin/env python3
"""Everything Frame keeps stays in the folder it was started in, or in FRAME_PROJECT. Other programs rely on this."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile

import cv2
import numpy as np

FRAME = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "frame")
fails = 0


def say(ok, text, more=""):
    global fails
    fails += not ok
    print("%-5s %s%s" % ("ok" if ok else "FAIL", text, "" if ok else "\n" + str(more)))


def files(root):
    out = {}
    for a, _, fs in os.walk(root):
        for f in fs:
            with open(os.path.join(a, f), "rb") as h:
                out[os.path.relpath(os.path.join(a, f), root)] = hashlib.sha256(h.read()).hexdigest()
    return out


def go(where, *a, project=None):
    e = {k: v for k, v in os.environ.items() if k != "FRAME_PROJECT"}
    r = subprocess.run([sys.executable, "-B", FRAME, *a], cwd=where, env=dict(e, **({"FRAME_PROJECT": project} if project else {})), capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


def names(where, project=None):
    return sorted((r["name"], r["type"]) for r in json.loads(go(where, "status", "--json", project=project)[1])["projects"])


def fill(where, project, said, seed):
    """A request with one version, and a film, through the real commands."""
    here = project if project and os.path.isabs(project) else os.path.join(where, project or "")
    out = [go(where, "new", "mug", "photo", "--words", said, project=project)]
    f = os.path.join(here, "frame-work", "mug", "request.json")
    with open(f) as h:
        q = json.load(h)
    q.update(shape="16:9", use="a card", style="photo", must=["The mug is red", "The table is wooden"], assumed=["Morning light"])
    with open(f, "w") as h:
        json.dump(q, h)
    cv2.imwrite(os.path.join(here, "one picture.png"), np.random.default_rng(seed).integers(0, 255, (720, 1280, 3), np.uint8))
    out += [go(where, *a, project=project) for a in (("agree", "mug", "--words", "yes"), ("add", "mug", "one picture.png"), ("film", "new", "kite", "--style", "painted", "--title", said))]
    return [o for o in out if o[0]]


with tempfile.TemporaryDirectory() as d:
    d = os.path.realpath(d)
    a, b, c, other = (os.path.join(d, n) for n in ("My films", "Second film", "Third film", "elsewhere"))
    for n in (a, b, c, other):
        os.makedirs(n)
    both = [("kite", "film"), ("mug", "photo")]
    say(not (bad := fill(a, None, "a red mug", 1)) and names(a) == both, "a request and a film work in a folder with a space in its name", bad)
    was = files(a)
    say(not (bad := fill(b, None, "a red cup", 2)) and files(a) == was, "the same names in another folder don't touch the first", bad)
    say([json.loads(go(x, "show", "mug", "--json")[1])["words"] for x in (a, b)] == ["a red mug", "a red cup"], "and each folder answers with its own")
    say(json.loads(go(a, "show", "kite", "--json")[1])["film"]["title"] == "a red mug", "for films too")
    both_were = files(a), files(b)
    say(not (bad := fill(other, c, "a red jug", 3)) and not files(other) and names(other, c) == both, "FRAME_PROJECT holds requests and films alike, and nothing is left where it ran", (bad, files(other)))
    say(names(other) == [] and (files(a), files(b)) == both_were and sorted(os.listdir(d)) == sorted(["My films", "Second film", "Third film", "elsewhere"]), "no folder shows or changes another's")
    os.makedirs(os.path.join(other, "in here"))
    say(not (bad := fill(other, "in here", "a red pot", 4)) and names(other, "in here") == both and set(os.listdir(other)) == {"in here"}, "a relative FRAME_PROJECT works the same", (bad, os.listdir(other)))
    n, t = go(other, "status", "--json", project=os.path.join(d, "gone"))
    say(n == 1 and "isn't a folder" in t and not os.path.exists(os.path.join(d, "gone")), "a FRAME_PROJECT that isn't there is an error, not an empty list", t)
print("\n%d failed" % fails)
sys.exit(int(fails > 0))
