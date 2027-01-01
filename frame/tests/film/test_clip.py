#!/usr/bin/env python3
"""Tests clip_check.py on made-up clips whose movement is known exactly.

  python3 tests/film/test_clip.py
"""
import contextlib
import io
import os
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "film"))
import cv2
import numpy as np
import clip_check

W, H, FPS = 960, 540, 24
rng = np.random.default_rng(7)
fails = 0


def say(ok, text):
    global fails
    fails += not ok
    print("%s  %s" % ("ok  " if ok else "FAIL", text))


def paint(seed_size, w, h):
    """Blotchy texture, a bit like brushwork."""
    s = rng.integers(40, 215, (h // seed_size + 2, w // seed_size + 2, 3), np.uint8)
    return cv2.GaussianBlur(cv2.resize(s, (w, h), interpolation=cv2.INTER_CUBIC), (0, 0), 1.2)


ROOM, OTHER, CUP = paint(14, W, H), 255 - paint(20, W, H) // 2, paint(8, 90, 90)


def clip(path, n=72, zoom=0.0, pan=0.0, cup=0.0, cut=None, noise=2):
    out = cv2.VideoWriter(path, cv2.VideoWriter_fourcc(*"mp4v"), FPS, (W, H))
    for i in range(n):
        t = i / (n - 1)
        f = (OTHER if cut and i >= cut else ROOM).copy()
        x = int(430 + cup * H * t)
        f[250:340, x:x + 90] = CUP
        s = 1 + zoom * t
        M = np.float32([[s, 0, W / 2 * (1 - s) + pan * W * t], [0, s, H / 2 * (1 - s)]])
        f = cv2.warpAffine(f, M, (W, H), borderMode=cv2.BORDER_REFLECT)
        out.write(np.clip(f + rng.normal(0, noise, f.shape), 0, 255).astype(np.uint8))
    out.release()


def run(*args):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        bad = clip_check.main(list(args))
    return bad, buf.getvalue()


BOX = "430,250,90,90"
with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, "a.mp4")
    clip(p)
    m = clip_check.measure(p, [("cup", [430, 250, 90, 90])])
    say(abs(m["zoom"]) < 0.3 and m["pan"] < 0.3, "still clip: camera reads still (%.2f%%, %.2f%%)" % (m["zoom"], m["pan"]))
    say(m["items"]["cup"] and m["items"]["cup"][0] < 0.3, "still clip: cup reads still")
    say(m["busy"][0] < 2, "still clip: nothing moving")
    say(run(p, "--seconds", "3", "--cuts", "0", "--zoom=-1:1", "--pan", "1", "--still", "cup=" + BOX)[0] == 0, "still clip passes strict limits")
    say(run(p, "--seconds", "6")[0] == 1, "wrong length is a miss")

    for z in (0.10, -0.08, 0.30):
        clip(p, zoom=z)
        m = clip_check.measure(p, [("cup", [430, 250, 90, 90])])
        say(abs(m["zoom"] - z * 100) < 1, "zoom %+.0f%% reads %+.1f%%" % (z * 100, m["zoom"]))
        c = m["items"]["cup"]
        say(c and c[0] < 1, "  and the cup isn't blamed for the camera's move")
        say(c and abs(c[2] - z * 100) < 2, "  and the cup's own growth reads %s" % (c and "%+.1f%%" % c[2]))
    say(run(p, "--zoom", "0:5")[0] == 1, "too much zoom is a miss")

    clip(p, pan=0.06)
    m = clip_check.measure(p)
    say(abs(m["pan"] - 6) < 0.5, "slide 6%% reads %.1f%%" % m["pan"])

    clip(p, cup=0.10, zoom=0.05)
    m = clip_check.measure(p, [("cup", [430, 250, 90, 90])])
    r = m["items"]["cup"]
    say(r and abs(r[0] - 10.5) < 1, "cup sliding 10%% during a zoom reads %s" % (r and "%.1f%%" % r[0]))
    say(abs(m["zoom"] - 5) < 1, "  and the zoom still reads %.1f%%" % m["zoom"])
    say(run(p, "--still", "cup=" + BOX)[0] == 1, "a drifting cup is a miss")
    say(run(p, "--moves", "cup=" + BOX + ":15")[0] == 0, "a cup allowed to move 15% passes")
    clip(p, cup=0.03)
    say(run(p, "--still", "cup=" + BOX)[0] == 1, "a cup drifting only 3% is a miss")

    clip(p, cut=36)
    m = clip_check.measure(p)
    say(len(m["cuts"]) == 1 and abs(m["cuts"][0] - 1.5) < 0.05, "one cut found at 1.5 s: %s" % m["cuts"])
    say(run(p, "--cuts", "0")[0] == 1, "an unwanted cut is a miss")

    out = cv2.VideoWriter(p, cv2.VideoWriter_fourcc(*"mp4v"), FPS, (W, H))
    for i in range(48):
        out.write(np.full((H, W, 3), 90, np.uint8))
    out.release()
    bad, text = run(p, "--zoom=-1:1", "--still", "cup=" + BOX)
    say(bad == 2 and "UNSURE" in text, "a blank clip is UNSURE, never a pass")

print("\n%d failed" % fails)
sys.exit(1 if fails else 0)
